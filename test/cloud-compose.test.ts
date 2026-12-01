import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";

const read = (name: string) => readFile(new URL(`../${name}`, import.meta.url), "utf8");

test("production compose does not publish the worker or reuse the fixture subnet", async () => {
  const production = await read("docker-compose.production.yml");
  const synthetic = await read("docker-compose.cloud-synthetic.yml");
  const funnel = await read("docker-compose.funnel.yml");
  const local = await read("docker-compose.yml");
  const internal = await read("docker-compose.production.internal.yml");
  const egress = await read("docker/vfdiag-egress.sh");

  assert.equal(/^\s*ports:/m.test(production), false);
  assert.equal(production.includes("8787:8787"), false);
  assert.equal(production.includes("172.16.50.0/24"), false);
  assert.match(production, /VFDIAG_PRODUCTION:\s*"1"/);
  assert.match(production, /VFDIAG_EGRESS_ALLOW:\s*"none"/);
  assert.match(production, /VFDIAG_SYNTHETIC_HOSTS:\s*""/);
  assert.equal(production.includes("VFDIAG_QWEN_API_KEY"), false);
  assert.match(production, /VFDIAG_SITE_MODEL_BUDGET_CNY:\s*"6"/);
  assert.match(production, /VFDIAG_LOCAL_ONLY:\s*"0"/);
  assert.match(production, /VFDIAG_FUNNEL:\s*"0"/);
  assert.match(production, /vfdiag-worker:\$\{VFDIAG_GIT_SHA/);
  assert.match(production, /restart:\s*unless-stopped/);
  assert.match(production, /mem_limit:\s*3g/);
  assert.match(production, /subnet:\s*172\.16\.80\.0\/24/);
  assert.match(production, /APT_MIRROR:\s*\$\{VFDIAG_APT_MIRROR:-\}/);
  assert.equal(production.includes("mirrors.tencentyun.com"), false);

  assert.equal(synthetic.includes("172.16.50.0/24"), false);
  assert.equal(/^\s*ports:/m.test(synthetic), false);
  assert.match(synthetic, /VFDIAG_PRODUCTION:\s*"0"/);
  assert.match(synthetic, /VFDIAG_SYNTHETIC_HOSTS:\s*fixture-site/);
  assert.match(synthetic, /VFDIAG_EGRESS_ALLOW:\s*172\.16\.88\.0\/24/);
  assert.match(synthetic, /subnet:\s*172\.16\.88\.0\/24/);
  assert.match(synthetic, /VFDIAG_QWEN_API_KEY:\s*""/);

  assert.match(funnel, /172\.16\.50\.0\/24/);
  assert.match(local, /127\.0\.0\.1:8787:8787/);
  assert.equal(local.includes("0.0.0.0:8787"), false);
  assert.match(internal, /\$\{VFDIAG_PRIVATE_BIND:\?\}:4443:4443/);
  assert.equal(internal.includes("0.0.0.0:4443"), false);
  assert.equal(internal.includes("8787:8787"), false);
  assert.match(internal, /profiles:\s*\["internal-https"\]/);
  const posture = await read("docker-compose.production.posture.yml");
  assert.equal(/^\s*ports:/m.test(posture), false);
  assert.match(posture, /vfdiag-production-posture-data/);
  assert.match(posture, /172\.16\.81\.0\/24/);
  assert.match(egress, /VFDIAG_EGRESS_ALLOW-none/);
  assert.match(egress, /192\.0\.0\.0\/24/);
  assert.equal(egress.includes(":-172.16.50.0/24"), false);
});
