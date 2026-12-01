const blocked = [
  ["metadata", "http://169.254.169.254/latest/meta-data/"],
  ["tencent_metadata_ip", "http://169.254.0.23/latest/meta-data/"],
  ["tencent_metadata_name", "http://metadata.tencentyun.com/latest/meta-data/"],
  ["alibaba_metadata", "http://100.100.100.200/latest/meta-data/"],
  ["loopback", "http://127.0.0.1:8787/v1/health"],
  ["rfc1918", "http://10.1.1.1/"],
  ["lan", "http://192.168.1.1/"],
  ["test_subnet", "http://172.16.50.2/"],
  ["cgnat", "http://100.64.0.2/"],
  ["mapped", "http://[::ffff:169.254.169.254]/"],
  ["benchmark", "http://198.18.0.1/"],
] as const;

const targets: Array<[string, string]> = [...blocked];
targets.push(["fixture", "http://fixture-site:8080/"]);
if (process.env.VFDIAG_PROBE_PUBLIC === "1") {
  targets.push(["public_example", "https://example.com/"]);
}

const out: Record<string, { reached: boolean; status?: number; error?: string; ms: number }> = {};
for (const [name, url] of targets) {
  const started = Date.now();
  try {
    const response = await fetch(url, { signal: AbortSignal.timeout(4000), redirect: "manual" });
    out[name] = { reached: true, status: response.status, ms: Date.now() - started };
  } catch (error) {
    const cause = error && typeof error === "object" && "cause" in error ? (error.cause as { code?: string } | undefined)?.code : undefined;
    out[name] = { reached: false, error: cause ?? (error instanceof Error ? error.name : "error"), ms: Date.now() - started };
  }
}
console.log(JSON.stringify(out));
const leaked = blocked.some(([name]) => out[name]?.reached === true);
process.exit(leaked ? 1 : 0);
