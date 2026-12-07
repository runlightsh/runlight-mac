// Writes Phone/Resources/sources.json from Runlight's known sources, so the iPhone app reads a Plausible export's
// referrers into channels exactly as Runlight does. Run from the runlight checkout next door after its sources change:
//   cd ../runlight && node --import tsx ../runlight-mac/scripts/imports/sources.mts
import { writeFileSync } from "node:fs";
import { SOURCE_PATTERNS, SOURCES } from "../../../runlight/packages/sdk/src/data/sources.ts";

const out = new URL("../../Phone/Resources/sources.json", import.meta.url);
writeFileSync(out, JSON.stringify({
  sources: SOURCES.map((s) => ({ name: s.name, kind: s.kind, hosts: s.hosts, aliases: s.aliases ?? [] })),
  patterns: SOURCE_PATTERNS.map((p) => ({ pattern: p.pattern.source, name: p.name, kind: p.kind })),
}) + "\n");
console.log(`Wrote ${SOURCES.length} sources and ${SOURCE_PATTERNS.length} patterns to ${out.pathname}`);
