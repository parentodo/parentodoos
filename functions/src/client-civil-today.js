const { addDays } = require("./lifecycle-retention");
const { isoDateString, isStrictCivilDate } = require("./lifecycle-dates");

// Q-03: a request carries the app's civil today. The server takes it only within one day of its own UTC date,
// which covers every time zone (UTC-12 to UTC+14), and refuses anything else rather than guess the client's day.
function acceptedClientCivilToday(value, now) {
  if (!isStrictCivilDate(value)
    || value < isoDateString(addDays(now, -1))
    || value > isoDateString(addDays(now, 1))) {
    throw new Error("invalid_client_today");
  }
  return value;
}

module.exports = { acceptedClientCivilToday };
