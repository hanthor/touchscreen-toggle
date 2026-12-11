// Tests for extension/extension.js with the GNOME Shell modules stubbed out.
//
// Run: node --test tests/extension.test.mjs
import assert from 'node:assert/strict';
import {register} from 'node:module';
import {beforeEach, describe, it} from 'node:test';

const HELPER = '/usr/local/libexec/gnome-touchscreen-toggle';

// Scripted replies for Gio.Subprocess, keyed by the helper subcommand.
const calls = [];
let replies = {};

class FakeSubprocess {
    constructor(argv) {
        this.argv = argv;
        this.reply = replies[argv[argv.length - 1]] ?? {stdout: '', stderr: '', status: 0};
    }
    async communicate_utf8_async() {
        return [this.reply.stdout, this.reply.stderr];
    }
    get_successful() { return this.reply.status === 0; }
    get_exit_status() { return this.reply.status; }
}

class FakeWidget {
    // GObject.registerClass classes are built through _init, so the stub
    // constructor hands its arguments to it the way GObject does.
    constructor(...args) { this._init(...args); }
    _init(props = {}) { Object.assign(this, props); this.handlers = {}; this.quickSettingsItems = []; }
    connect(name, fn) { this.handlers[name] = fn; }
    destroy() { this.destroyed = true; }
}

globalThis.__gnome = {
    notifications: [],
    panel: {statusArea: {quickSettings: {added: [], addExternalIndicator(i) { this.added.push(i); }}}},
    Gio: {
        _promisify() {},
        Subprocess: {new(argv) { calls.push(argv); return new FakeSubprocess(argv); }},
        SubprocessFlags: {STDOUT_PIPE: 1, STDERR_PIPE: 2},
    },
    GObject: {registerClass: cls => cls},
    Extension: class {},
    QuickToggle: FakeWidget,
    SystemIndicator: FakeWidget,
};
globalThis.__gnome.Gio.Subprocess.prototype = FakeSubprocess.prototype;

register('./extension-loader.mjs', import.meta.url);
const {default: ToggleExtension} = await import('../extension/extension.js');

// The toggle and indicator classes are not exported; reach them through the
// indicator that enable() registers.
function enableExtension() {
    const ext = new ToggleExtension();
    ext.enable();
    const indicator = globalThis.__gnome.panel.statusArea.quickSettings.added.at(-1);
    return {ext, indicator, toggle: indicator.quickSettingsItems[0]};
}

const flush = () => new Promise(resolve => setImmediate(resolve));

beforeEach(() => {
    calls.length = 0;
    replies = {};
    globalThis.__gnome.notifications.length = 0;
    globalThis.__gnome.panel.statusArea.quickSettings.added.length = 0;
});

describe('refresh on startup', () => {
    it('shows On and stays reactive when the helper reports enabled', async () => {
        replies.status = {stdout: 'enabled\n', stderr: '', status: 0};
        const {toggle} = enableExtension();
        await flush();
        assert.deepEqual(calls[0], [HELPER, 'status']);
        assert.equal(toggle.checked, true);
        assert.equal(toggle.subtitle, 'On');
        assert.equal(toggle.reactive, true);
    });

    it('shows Off when the helper reports anything but enabled', async () => {
        replies.status = {stdout: 'disabled\n', stderr: '', status: 0};
        const {toggle} = enableExtension();
        await flush();
        assert.equal(toggle.checked, false);
        assert.equal(toggle.subtitle, 'Off');
    });

    it('marks the toggle Unavailable and non-reactive when status fails', async () => {
        replies.status = {stdout: '', stderr: 'no touchscreen found\n', status: 1};
        const {toggle} = enableExtension();
        await flush();
        assert.equal(toggle.subtitle, 'Unavailable');
        assert.equal(toggle.reactive, false);
        assert.deepEqual(globalThis.__gnome.notifications, []);
    });
});

describe('clicking the toggle', () => {
    for (const [checked, verb] of [[true, 'enable'], [false, 'disable']]) {
        it(`runs pkexec ${verb} when checked is ${checked}, then re-reads status`, async () => {
            replies.status = {stdout: 'disabled', stderr: '', status: 0};
            const {toggle} = enableExtension();
            await flush();
            calls.length = 0;
            replies.status = {stdout: checked ? 'enabled' : 'disabled', stderr: '', status: 0};
            toggle.checked = checked;
            toggle.handlers.clicked();
            await flush();
            assert.deepEqual(calls, [['pkexec', HELPER, verb], [HELPER, 'status']]);
            assert.equal(toggle.subtitle, checked ? 'On' : 'Off');
            assert.equal(toggle.reactive, true);
        });
    }

    it('notifies with the helper stderr and still refreshes when the action fails', async () => {
        replies.status = {stdout: 'disabled', stderr: '', status: 0};
        const {toggle} = enableExtension();
        await flush();
        calls.length = 0;
        replies.enable = {stdout: '', stderr: 'Error executing command as another user\n', status: 126};
        toggle.checked = true;
        toggle.handlers.clicked();
        await flush();
        assert.deepEqual(globalThis.__gnome.notifications,
            [['Touchscreen Toggle', 'Error executing command as another user']]);
        assert.deepEqual(calls.at(-1), [HELPER, 'status']);
        assert.equal(toggle.checked, false);
    });

    it('falls back to the exit status when the helper wrote nothing to stderr', async () => {
        replies.status = {stdout: 'disabled', stderr: '', status: 0};
        const {toggle} = enableExtension();
        await flush();
        replies.disable = {stdout: '', stderr: '  \n', status: 3};
        toggle.checked = false;
        toggle.handlers.clicked();
        await flush();
        assert.equal(globalThis.__gnome.notifications[0][1], 'Helper exited with status 3');
    });
});

describe('extension lifecycle', () => {
    it('registers one indicator on enable and destroys it with its items on disable', () => {
        const {ext, indicator, toggle} = enableExtension();
        assert.equal(globalThis.__gnome.panel.statusArea.quickSettings.added.length, 1);
        ext.disable();
        assert.equal(toggle.destroyed, true);
        assert.equal(indicator.destroyed, true);
        assert.equal(ext._indicator, null);
    });

    it('tolerates disable without a prior enable', () => {
        assert.doesNotThrow(() => new ToggleExtension().disable());
    });
});
