let hooks = {};

module.exports = {
  set(next = {}) {
    hooks = next;
  },
  get() {
    return hooks;
  },
};
