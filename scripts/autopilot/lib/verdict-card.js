"use strict";

function notBuilt() {
  throw new Error("verdict-card is not built yet");
}

module.exports = {
  cardId: notBuilt,
  buildCard: notBuilt,
  renderCard: notBuilt,
  renderDesignerBlock: notBuilt,
};
