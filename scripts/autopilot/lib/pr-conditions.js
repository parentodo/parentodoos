"use strict";

function notBuilt() {
  throw new Error("pr-conditions is not built yet");
}

module.exports = {
  CONDITIONS: [],
  evaluateConditions: notBuilt,
  recommend: notBuilt,
  recommendWithReason: notBuilt,
  ANGLE_LANES: [],
  trustHits: notBuilt,
  needsLiveProof: notBuilt,
};
