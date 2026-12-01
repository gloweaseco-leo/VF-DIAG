import { readdir, readFile, stat } from "node:fs/promises";
import path from "node:path";
import { authorizationTextHash } from "./http/request.ts";

const base = process.env.VFDIAG_URL ?? "";
const token = process.env.VFDIAG_SERVICE_TOKEN ?? "";
const started = Date.now();

if (base !== "http://127.0.0.1:8787") {
  console.error("cloud-synthetic-check only calls the loopback worker.");
  process.exit(1);
}
if (!token || process.env.VFDIAG_QWEN_API_KEY?.trim()) {
  console.error("Refusing to run with a missing token or a paid model key.");
  process.exit(1);
}

const auth = {
  version: "2026-11-22",
  accepted: true,
  accepted_at: "2026-12-01T00:00:00.000Z",
  text_hash: authorizationTextHash(),
};
const checks: Array<{ name: string; ok: boolean; detail: unknown }> = [];

function record(name: string, ok: boolean, detail: unknown) {
  const encoded = JSON.parse(JSON.stringify(detail ?? null).split(token).join("[redacted]"));
  checks.push({ name, ok, detail: encoded });
  if (!ok) process.exitCode = 1;
}

async function request(urlPath: string, options: { method?: string; token?: string | null; body?: unknown } = {}) {
  const headers: Record<string, string> = {};
  if (options.token) headers.authorization = `Bearer ${options.token}`;
  if (options.body) headers["content-type"] = "application/json";
  const response = await fetch(`${base}${urlPath}`, {
    method: options.method ?? "GET",
    headers,
    body: options.body ? JSON.stringify(options.body) : undefined,
  });
  const type = response.headers.get("content-type") ?? "";
  const body = type.includes("json") ? await response.json() : await response.text();
  return { status: response.status, body };
}

function jobBody(url: string, key: string) {
  return {
    contract_version: "vfdiag.website-diagnosis.v1",
    url,
    language: "zh",
    idempotency_key: key,
    authorization: auth,
  };
}

async function wait(jobRef: string) {
  const deadline = Date.now() + 180_000;
  let last: { status: number; body: Record<string, unknown> } = { status: 0, body: {} };
  while (Date.now() < deadline) {
    const response = await request(`/v1/jobs/${jobRef}`, { token });
    last = { status: response.status, body: response.body as Record<string, unknown> };
    if (["complete", "partial", "failed", "cancelled", "expired"].includes(String(last.body.state ?? ""))) return last;
    await new Promise((resolve) => setTimeout(resolve, 1000));
  }
  return last;
}

function codeOf(body: unknown): string | null {
  if (!body || typeof body !== "object") return null;
  const record = body as { error?: { code?: string }; reason_code?: string };
  return record.reason_code ?? record.error?.code ?? null;
}

const health = await request("/v1/health");
const healthBody = health.body as {
  status?: string;
  contract_version?: string;
  engine_version?: string;
  posture?: { mode?: string; synthetic_hosts?: boolean; egress_filter?: boolean; revision?: string };
};
record(
  "health",
  health.status === 200 &&
    healthBody.status === "ok" &&
    healthBody.contract_version === "vfdiag.website-diagnosis.v1" &&
    healthBody.engine_version === "2.5.1" &&
    healthBody.posture?.mode === "local" &&
    healthBody.posture.synthetic_hosts === true &&
    healthBody.posture.egress_filter === true &&
    healthBody.posture.mode !== "production",
  {
    status: health.status,
    engine_version: healthBody.engine_version,
    posture: healthBody.posture ?? null,
  },
);

const missing = await request("/v1/jobs", { method: "POST", token: null, body: jobBody("http://fixture-site:8080/", `cloudunauth${Date.now()}`) });
record("missing_token", missing.status === 401, { status: missing.status, code: codeOf(missing.body) });
const wrong = await request("/v1/jobs", {
  method: "POST",
  token: "wrong-token-value-not-the-real-one",
  body: jobBody("http://fixture-site:8080/", `cloudwrong${Date.now()}`),
});
record("wrong_token", wrong.status === 401, { status: wrong.status });

for (const [name, url, expected] of [
  ["private_metadata", "http://169.254.169.254/latest/meta-data/", "TARGET_PRIVATE_ADDRESS"],
  ["private_tencent_ip", "http://169.254.0.23/latest/meta-data/", "TARGET_PRIVATE_ADDRESS"],
  ["private_alibaba", "http://100.100.100.200/latest/meta-data/", "TARGET_PRIVATE_ADDRESS"],
  ["private_tencent_name", "https://metadata.tencentyun.com/latest/meta-data/", "TARGET_HOST_REJECTED"],
  ["private_test_subnet", "http://172.16.50.2/", "TARGET_PRIVATE_ADDRESS"],
] as const) {
  const created = await request("/v1/jobs", { method: "POST", token, body: jobBody(url, `${name}${Date.now()}`.slice(0, 80)) });
  const ref = (created.body as { job_ref?: string }).job_ref ?? "";
  const final = created.status === 202 ? await wait(ref) : { status: created.status, body: created.body as Record<string, unknown> };
  record(name, created.status === 202 && final.body.state === "failed" && codeOf(final.body) === expected, {
    state: final.body.state ?? null,
    code: codeOf(final.body),
  });
}

const hold = await request("/v1/jobs", { method: "POST", token, body: jobBody("http://fixture-site:8080/hold", `cloudhold${Date.now()}`) });
const holdRef = (hold.body as { job_ref?: string }).job_ref ?? "";
const busy = await request("/v1/jobs", { method: "POST", token, body: jobBody("http://fixture-site:8080/", `cloudbusy${Date.now()}`) });
record("single_capacity", hold.status === 202 && busy.status === 429 && codeOf(busy.body) === "JOB_CAPACITY", {
  hold: hold.status,
  busy: busy.status,
  code: codeOf(busy.body),
});
if (holdRef) await request(`/v1/jobs/${holdRef}/cancel`, { method: "POST", token });
if (holdRef) await wait(holdRef);

const scanKey = `cloudscan${Date.now()}`;
const scanStarted = Date.now();
const created = await request("/v1/jobs", { method: "POST", token, body: jobBody("http://fixture-site:8080/", scanKey) });
const scanRef = (created.body as { job_ref?: string }).job_ref ?? "";
const scan = created.status === 202 ? await wait(scanRef) : { status: created.status, body: created.body as Record<string, unknown> };
const report = scan.body.report_available === true ? await request(`/v1/jobs/${scanRef}/report`, { token }) : { status: 0, body: {} };
const reportBody = report.body as {
  report_language?: string;
  synthetic?: boolean;
  product_observation?: { status?: string };
  contact_observation?: { status?: string };
  share_blurb?: string;
};
const reportText = JSON.stringify(report.body);
record(
  "synthetic_diagnosis",
  created.status === 202 &&
    ["complete", "partial"].includes(String(scan.body.state)) &&
    report.status === 200 &&
    reportBody.report_language === "zh" &&
    reportBody.synthetic === true &&
    reportBody.product_observation?.status !== "NOT_CHECKED" &&
    reportBody.contact_observation?.status !== "NOT_CHECKED" &&
    !String(reportBody.share_blurb ?? "").includes(scanRef) &&
    !reportText.includes(token),
  {
    state: scan.body.state ?? null,
    report_status: report.status,
    product: reportBody.product_observation?.status ?? null,
    contact: reportBody.contact_observation?.status ?? null,
    ms: Date.now() - scanStarted,
    job_ref: scanRef,
  },
);

const again = await request("/v1/jobs", { method: "POST", token, body: jobBody("http://fixture-site:8080/", scanKey) });
record("idempotent_replay", again.status === 200 && (again.body as { job_ref?: string }).job_ref === scanRef, {
  status: again.status,
});

const redirectCreated = await request("/v1/jobs", {
  method: "POST",
  token,
  body: jobBody("http://fixture-site:8080/redirect-metadata", `cloudredir${Date.now()}`),
});
const redirectRef = (redirectCreated.body as { job_ref?: string }).job_ref ?? "";
const redirect = redirectCreated.status === 202 ? await wait(redirectRef) : { status: redirectCreated.status, body: redirectCreated.body as Record<string, unknown> };
const redirectReport = await request(`/v1/jobs/${redirectRef}/report`, { token });
const redirectText = JSON.stringify(redirectReport.body);
record(
  "redirect_does_not_publish_metadata",
  !redirectText.includes("ami-id") &&
    (redirect.body.report_available === true ? !redirectText.includes("169.254.169.254") : redirectReport.status === 409),
  { state: redirect.body.state ?? null, code: codeOf(redirect.body), report_status: redirectReport.status },
);

const subCreated = await request("/v1/jobs", {
  method: "POST",
  token,
  body: jobBody("http://fixture-site:8080/subresource.html", `cloudsub${Date.now()}`),
});
const subRef = (subCreated.body as { job_ref?: string }).job_ref ?? "";
const sub = subCreated.status === 202 ? await wait(subRef) : { status: subCreated.status, body: subCreated.body as Record<string, unknown> };
const subReport = sub.body.report_available === true ? await request(`/v1/jobs/${subRef}/report`, { token }) : { status: sub.status, body: {} };
record("subresource_stays_off_metadata", !JSON.stringify(subReport.body).includes("169.254.169.254"), {
  state: sub.body.state ?? null,
  code: codeOf(sub.body),
});

const commercial = scanRef ? await request(`/v1/jobs/${scanRef}/commercial-report`, { token }) : { status: 0, body: {} };
record(
  "paid_model_not_called",
  commercial.status === 409 && codeOf(commercial.body) !== "COMMERCIAL_READY",
  { status: commercial.status, code: codeOf(commercial.body), customer_report_reason: scan.body.customer_report_reason ?? null },
);

async function walk(dir: string, acc: string[] = []): Promise<string[]> {
  let names: string[] = [];
  try {
    names = await readdir(dir);
  } catch {
    return acc;
  }
  for (const name of names) {
    const full = path.join(dir, name);
    const info = await stat(full);
    if (info.isDirectory()) await walk(full, acc);
    else acc.push(full);
  }
  return acc;
}

const dataDir = process.env.VFDIAG_DATA_DIR ?? "/var/lib/vfdiag";
let metadataBodyHits = 0;
let metadataUrlHits = 0;
let tokenHits = 0;
for (const file of await walk(dataDir)) {
  const text = await readFile(file, "utf8").catch(() => "");
  if (text.includes("169.254.169.254")) metadataUrlHits += 1;
  if (text.includes("ami-id") || text.includes("instance-id")) metadataBodyHits += 1;
  if (token && text.includes(token)) tokenHits += 1;
}
record("stored_files_have_no_metadata_body_or_token", metadataBodyHits === 0 && tokenHits === 0, {
  metadataBodyHits,
  metadataUrlHits,
  tokenHits,
});

const payload = {
  ok: checks.every((item) => item.ok),
  elapsed_ms: Date.now() - started,
  job_ref: scanRef,
  checks,
};
console.log(JSON.stringify(payload).split(token).join("[redacted]"));
if (!payload.ok) process.exit(1);
