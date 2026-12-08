// formal/link adapter for {{ID}}_ui: how each model step is performed on the
// real page, and how the page's state is read in the model's variables
// (formal/link/browser_replay.cjs documents the interface).
exports.signIn = async (page, base) => { throw new Error('sign in through the real identity endpoints'); };
exports.open = async (page, base, host) => { throw new Error('load the page, ready for a first step'); };
exports.act = async (page, { action, args }, host) => { throw new Error(`perform ${action}(${args})`); };
exports.alpha = (page) => page.evaluate(() => { throw new Error('read the page in the model variables'); });
// The projection of the model state the page can show.
exports.expected = (state) => state;
