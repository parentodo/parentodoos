const { addDays } = require("./lifecycle-retention");
const { isoDateString, isStrictCivilDate } = require("./lifecycle-dates");
const { earliestCivilToday } = require("./lifecycle-shift");

// Q-03: a request carries the app's civil today. The server takes it only within one day of its own UTC date,
// which covers every time zone (UTC-12 to UTC+14), and refuses anything else rather than guess the client's day.
// App builds older than the today field send none (owner decision 2026-11-25): they get the critical-upgrade
// trigger's earliest civil today (UTC-12), so the Functions deploy does not wait for the app update.
function acceptedClientCivilToday(value, now) {
  if (value === undefined) return earliestCivilToday(now);
  if (!isStrictCivilDate(value)
    || value < isoDateString(addDays(now, -1))
    || value > isoDateString(addDays(now, 1))) {
    throw new Error("invalid_client_today");
  }
  return value;
}

module.exports = { acceptedClientCivilToday };
