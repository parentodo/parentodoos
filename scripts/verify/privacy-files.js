// The folder walk the source scan and the built-product check share.
const fs = require("node:fs");
const path = require("node:path");

// skip(name, rel): true leaves the folder name, found in rel, out. A symlinked folder is followed, as Xcode
// compiles what it holds; seen stops a symlink cycle.
function listFiles(dir, skip = () => false, rel = "", seen = new Set([fs.realpathSync(dir)])) {
  const out = [];
  for (const entry of fs.readdirSync(path.join(dir, rel), { withFileTypes: true })) {
    const next = path.join(rel, entry.name);
    const folder = entry.isDirectory() || (entry.isSymbolicLink() && isFolder(path.join(dir, next)));
    if (!folder) out.push(next);
    else if (!skip(entry.name, rel)) {
      const real = fs.realpathSync(path.join(dir, next));
      if (seen.has(real)) continue;
      seen.add(real);
      out.push(...listFiles(dir, skip, next, seen));
    }
  }
  return out;
}

function isFolder(file) {
  try {
    return fs.statSync(file).isDirectory();
  } catch {
    return false;
  }
}

function realPath(dir) {
  try {
    return fs.realpathSync(dir);
  } catch {
    return path.resolve(dir);
  }
}

module.exports = { listFiles, isFolder, realPath };
