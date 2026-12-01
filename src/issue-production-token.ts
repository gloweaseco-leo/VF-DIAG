import { randomBytes } from "node:crypto";
import { readFile, writeFile } from "node:fs/promises";
import { assertProductionPosture } from "./production.ts";

const envPath = new URL("../.env.production", import.meta.url);
const localPath = new URL("../.env", import.meta.url);

async function readToken(path: URL): Promise<string> {
  try {
    const text = await readFile(path, "utf8");
    return text.match(/^VFDIAG_SERVICE_TOKEN=(.*)$/m)?.[1]?.trim() ?? "";
  } catch {
    return "";
  }
}

function usable(token: string): boolean {
  try {
    assertProductionPosture({
      VFDIAG_PRODUCTION: "1",
      VFDIAG_SERVICE_TOKEN: token,
      VFDIAG_LOCAL_ONLY: "0",
      VFDIAG_FUNNEL: "0",
      VFDIAG_SYNTHETIC_HOSTS: "",
      VFDIAG_EGRESS_FILTER: "1",
      VFDIAG_EGRESS_ALLOW: "none",
    });
    return true;
  } catch {
    return false;
  }
}

const localToken = await readToken(localPath);
const existing = await readToken(envPath);
if (usable(existing) && existing !== localToken && !process.argv.includes("--rotate")) {
  console.log(".env.production already has an independent production token. The value was not printed.");
  process.exit(0);
}

let token = "";
for (let attempt = 0; attempt < 3 && !usable(token); attempt += 1) {
  token = randomBytes(32).toString("base64url");
  if (token === localToken) token = "";
}
if (!usable(token) || token === localToken) {
  console.error("Could not issue a production token that is distinct from the local token.");
  process.exit(1);
}

const body = [
  "# Cloud production credential. Not the local or Funnel token. Do not commit this file.",
  `VFDIAG_SERVICE_TOKEN=${token}`,
  "VFDIAG_PRODUCTION=1",
  "VFDIAG_LOCAL_ONLY=0",
  "VFDIAG_FUNNEL=0",
  "VFDIAG_SYNTHETIC_HOSTS=",
  "VFDIAG_EGRESS_FILTER=1",
  "VFDIAG_EGRESS_ALLOW=none",
  "VFDIAG_ALLOW_MODEL=",
  "VFDIAG_QWEN_API_KEY=",
  "VFDIAG_QWEN_BASE_URL=",
  "VFDIAG_PRINT_ORIGIN=",
  "VFDIAG_RENDER_TOKEN=",
  "VFDIAG_VERCEL_PROTECTION_BYPASS=",
  "",
].join("\n");
await writeFile(envPath, body, { mode: 0o600 });
console.log("Wrote .env.production. The token was not printed.");
console.log("Keep this file on the cloud host only. Do not paste it into chat, git, or the local .env.");
