// Test seam: afterStep(name, context) runs after each account deletion step and each archive cascade chunk.
let hooks = {};

module.exports = {
  set(next = {}) {
    hooks = next;
  },
  get() {
    return hooks;
  },
  async afterStep(name, context = {}) {
    if (hooks.afterStep) await hooks.afterStep(name, context);
  },
};
