// Module hooks that replace the GNOME Shell imports of extension/extension.js
// (gi://, resource:///) with stubs read from globalThis.__gnome, so the
// extension can be imported and driven outside GNOME Shell.
const SOURCES = {
    'gi://Gio': 'export default globalThis.__gnome.Gio;',
    'gi://GObject': 'export default globalThis.__gnome.GObject;',
    'resource:///org/gnome/shell/extensions/extension.js':
        'export const Extension = globalThis.__gnome.Extension;\n' +
        'export const gettext = s => s;',
    'resource:///org/gnome/shell/ui/main.js':
        'export const notifyError = (...a) => globalThis.__gnome.notifications.push(a);\n' +
        'export const panel = globalThis.__gnome.panel;',
    'resource:///org/gnome/shell/ui/quickSettings.js':
        'export const QuickToggle = globalThis.__gnome.QuickToggle;\n' +
        'export const SystemIndicator = globalThis.__gnome.SystemIndicator;',
};

export async function resolve(specifier, context, next) {
    if (specifier in SOURCES)
        return {url: `gnome-stub:${encodeURIComponent(specifier)}`, shortCircuit: true};
    return next(specifier, context);
}

export async function load(url, context, next) {
    if (!url.startsWith('gnome-stub:'))
        return next(url, context);
    const source = SOURCES[decodeURIComponent(url.slice('gnome-stub:'.length))];
    return {format: 'module', source, shortCircuit: true};
}
