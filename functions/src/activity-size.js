const { Timestamp, GeoPoint, DocumentReference, FieldValue } = require("firebase-admin/firestore");

const MAX_ACTIVITY_BYTES = 1024 * 1024;
const MAX_DOCUMENT_NAME_BYTES = 6 * 1024;
const ENVELOPE_BYTES = 16;
const serverTimestamp = FieldValue.serverTimestamp();
const stringBytes = (value) => Buffer.byteLength(value, "utf8") + 1;

// Storage accounting follows https://firebase.google.com/docs/firestore/storage-size.
// Each field and value also reserves 16 bytes for protobuf tags/lengths (at most
// three 1-byte tags and three 3-byte lengths below 1 MiB). Maps reserve 32 bytes.
// A full 6 KiB document-name allowance covers the qualified wire name separately.
// This is a conservative admission bound, not an exact protobuf measurement.
function activitySizeUpperBound(documentPath, data) {
  if (typeof documentPath !== "string" || !documentPath || documentPath.split("/").length % 2 !== 0
    || documentPath.split("/").some((part) => !part)) throw new Error("unsupported_activity_value");
  const ancestors = new Set();
  function valueBytes(value, depth, inArray = false) {
    if (depth > 20) throw new Error("unsupported_activity_value");
    let size;
    if (value === null || typeof value === "boolean") size = 1;
    else if (typeof value === "string") size = stringBytes(value);
    else if (typeof value === "number") size = 8;
    else if (value instanceof Date && !Number.isNaN(value.getTime())) size = 8;
    else if (value instanceof Timestamp) size = 8;
    else if (value instanceof GeoPoint) size = 16;
    else if (value instanceof DocumentReference) size = MAX_DOCUMENT_NAME_BYTES;
    else if (Buffer.isBuffer(value) || value instanceof Uint8Array) size = value.byteLength;
    else if (value instanceof FieldValue && value.isEqual(serverTimestamp) && !inArray) size = 8;
    else if (Array.isArray(value)) {
      if (inArray || ancestors.has(value)) throw new Error("unsupported_activity_value");
      ancestors.add(value);
      size = 32;
      for (const item of value) size += valueBytes(item, depth + 1, true);
      ancestors.delete(value);
    } else if (value && (Object.getPrototypeOf(value) === Object.prototype || Object.getPrototypeOf(value) === null)) {
      if (ancestors.has(value) || Object.getOwnPropertySymbols(value).length) throw new Error("unsupported_activity_value");
      ancestors.add(value);
      size = mapBytes(value, depth);
      ancestors.delete(value);
    } else throw new Error("unsupported_activity_value");
    return size + ENVELOPE_BYTES;
  }
  function mapBytes(value, depth) {
    return 32 + Object.entries(Object.getOwnPropertyDescriptors(value)).reduce((sum, [key, descriptor]) => {
      if (!descriptor.enumerable || !("value" in descriptor)) throw new Error("unsupported_activity_value");
      return sum + stringBytes(key) + ENVELOPE_BYTES + valueBytes(descriptor.value, depth + 1);
    }, 0);
  }
  if (!data || Object.getPrototypeOf(data) !== Object.prototype) throw new Error("unsupported_activity_value");
  return documentPath.split("/").reduce((sum, part) => sum + stringBytes(part), 16)
    + MAX_DOCUMENT_NAME_BYTES + ENVELOPE_BYTES + mapBytes(data, 0);
}

function assertActivityFits(documentPath, data) {
  if (activitySizeUpperBound(documentPath, data) > MAX_ACTIVITY_BYTES) {
    throw new Error("activity_size_exceeded");
  }
}

module.exports = { activitySizeUpperBound, assertActivityFits, MAX_ACTIVITY_BYTES };
