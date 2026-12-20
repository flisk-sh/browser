// Usage: bun scripts/factory-checks/no-sh-predicate.ts <dir>
// Exits 1 if engine/engine.test.ts under <dir> spawns `"sh", "-c"` (not portable to Windows).
import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";

// The command line names only the checkout to work in; the file read inside it is fixed.
try { process.chdir(process.argv[process.argv.length - 1]); } catch { process.exit(0); }   // no such directory: nothing to check
const file = join("engine", "engine.test.ts");
if (existsSync(file) && readFileSync(file, "utf8").includes('"sh", "-c"')) {
  console.error(`${join(process.cwd(), file)}: spawns "sh", "-c" (not portable to Windows)`);
  process.exit(1);
}
