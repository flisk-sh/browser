// Usage: bun scripts/factory-checks/no-sh-predicate.ts <dir>
// Exits 1 if engine/engine.test.ts under <dir> spawns `"sh", "-c"` (not portable to Windows).
import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";

const dir = process.argv[process.argv.length - 1];
const file = join(dir, "engine", "engine.test.ts");
if (existsSync(file) && readFileSync(file, "utf8").includes('"sh", "-c"')) {
  console.error(`${file}: spawns "sh", "-c" (not portable to Windows)`);
  process.exit(1);
}
