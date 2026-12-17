// What the desktop shell's webviews run before a page's scripts
// (desktop/src-tauri/src/operations.rs SHELL_SCRIPT): TaskHost pages tile
// their sections only there. Browser tests of the tiled layout add it with
// page.addInitScript / context.addInitScript.
exports.desktopShell = () => { window.bizkitShell = 'desktop'; };
