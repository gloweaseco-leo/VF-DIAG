import { lookup } from "node:dns/promises";
import path from "node:path";
import { assertServiceToken } from "./http/request.ts";
import { createHttpServer } from "./http/server.ts";
import { assertProductionPosture, readServicePosture } from "./production.ts";
import { fetchPrintPdf } from "./commercial/pdf.ts";
import { createProductionAnalyzer } from "./commercial/qwen.ts";
import { readBudgetCaps } from "./jobs/admission.ts";
import { createJobService } from "./jobs/service.ts";
import { runSiteOne } from "./siteone/run.ts";

assertProductionPosture(process.env);
const production = process.env.VFDIAG_PRODUCTION === "1";
const funnel = process.env.VFDIAG_FUNNEL === "1";
const token = assertServiceToken(process.env.VFDIAG_SERVICE_TOKEN, {
  localOnly: process.env.VFDIAG_LOCAL_ONLY === "1",
  funnel,
  production,
});
const port = Number(process.env.VFDIAG_PORT ?? 8787);
const bind = process.env.VFDIAG_BIND ?? "127.0.0.1";
const dataDir = process.env.VFDIAG_DATA_DIR ?? path.join(process.cwd(), "data");
const siteoneBin = process.env.SITEONE_BIN ?? "siteone-crawler";
const syntheticHosts = new Set(
  (process.env.VFDIAG_SYNTHETIC_HOSTS ?? "")
    .split(",")
    .map((host) => host.trim().toLowerCase())
    .filter(Boolean),
);

const qwenKey = process.env.VFDIAG_QWEN_API_KEY;
const printOrigin = process.env.VFDIAG_PRINT_ORIGIN;
const renderToken = process.env.VFDIAG_RENDER_TOKEN;
const budgets = readBudgetCaps(process.env);
console.log(`budget caps site_fen=${budgets.siteFen} daily_fen=${budgets.dailyFen} monthly_fen=${budgets.monthlyFen}`);
const jobs = createJobService({
  dataDir,
  syntheticHosts,
  budgets,
  lookup: async (hostname) => {
    const records = await lookup(hostname, { all: true, verbatim: true });
    return records.map((record) => record.address);
  },
  run: (options) => runSiteOne({ ...options, bin: siteoneBin }),
  analyze: qwenKey ? createProductionAnalyzer({ apiKey: qwenKey, baseUrl: process.env.VFDIAG_QWEN_BASE_URL?.trim() || undefined }) : undefined,
  renderPdf: printOrigin && renderToken && renderToken.length >= 32
    ? (input) => fetchPrintPdf({ ...input, origin: printOrigin, token: renderToken })
    : undefined,
});

await jobs.recover();
const server = createHttpServer({
  token,
  jobs,
  ratePerMinute: funnel ? 180 : 0,
  posture: readServicePosture(process.env, syntheticHosts.size),
});
server.listen(port, bind, () => {
  console.log(`vf-diag listening on ${bind}:${port}`);
});
