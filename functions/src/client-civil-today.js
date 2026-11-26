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

// Far above the longest IANA id (32 characters), so the cap refuses only junk before Intl parses it.
const MAX_TIME_ZONE_LENGTH = 64;
// Foundation names a fixed-offset zone (TimeZone(secondsFromGMT:)) "GMT+0530" or "GMT-0800", and iOS sends that
// identifier as it is. Intl refuses the form, so the server reads it here, within the offsets real zones use.
const FOUNDATION_OFFSET = /^GMT([+-])(\d{2})(\d{2})$/;
const MAX_EAST_MINUTES = 14 * 60;
const MAX_WEST_MINUTES = 12 * 60;
// The IANA id grammar: "/"-separated names of ASCII letters, digits, "_", "+" and "-", starting with a letter. Node 22
// and 26 Intl also read offset ids, among them ones that start with U+2212 MINUS SIGN ("−23:59", a day before any real
// zone's); this refuses every offset id, whatever sign character it uses.
const IANA_ID = /^[A-Za-z][A-Za-z0-9_+-]*(\/[A-Za-z0-9_+-]+)*$/;

function foundationOffsetMinutes(timeZone) {
  const match = FOUNDATION_OFFSET.exec(timeZone);
  if (!match) return null;
  const [, sign, hours, minutes] = match;
  const total = Number(hours) * 60 + Number(minutes);
  if (Number(minutes) >= 60 || total > (sign === "+" ? MAX_EAST_MINUTES : MAX_WEST_MINUTES)) {
    throw new Error("invalid_client_time_zone");
  }
  return sign === "+" ? total : -total;
}

// Q-03 for shifts (SR-006, lead decision 2026-11-25): a shift request names the device's IANA time zone, and the
// server takes the civil date of its own clock in that zone when it evaluates the request. A day the client stamps
// is stale when the request crosses the device's local midnight before it is evaluated (in flight, or sent hours
// later by a suspended app). A request with no zone (builds before the field) gets the earliest civil today (UTC-12),
// the same transition rule as acceptedClientCivilToday. Whatever the runtime's Intl reads, a day outside the dates of
// UTC-12 and UTC+14 is refused, so no id can make a past window current.
function shiftCivilToday(timeZone, now) {
  if (timeZone === undefined) return earliestCivilToday(now);
  if (typeof timeZone !== "string" || timeZone.length > MAX_TIME_ZONE_LENGTH || !IANA_ID.test(timeZone)) {
    throw new Error("invalid_client_time_zone");
  }
  const day = zoneCivilDate(timeZone, now);
  if (day < earliestCivilToday(now) || day > isoDateString(new Date(now.getTime() + MAX_EAST_MINUTES * 60000))) {
    throw new Error("invalid_client_time_zone");
  }
  return day;
}

function zoneCivilDate(timeZone, now) {
  const offset = foundationOffsetMinutes(timeZone);
  if (offset !== null) return isoDateString(new Date(now.getTime() + offset * 60000));
  let parts;
  try {
    parts = new Intl.DateTimeFormat("en-US", {
      timeZone, calendar: "gregory", numberingSystem: "latn", year: "numeric", month: "2-digit", day: "2-digit",
    }).formatToParts(now);
  } catch {
    throw new Error("invalid_client_time_zone");
  }
  const part = (type) => parts.find((entry) => entry.type === type).value;
  return `${part("year")}-${part("month")}-${part("day")}`;
}

module.exports = { acceptedClientCivilToday, shiftCivilToday };
