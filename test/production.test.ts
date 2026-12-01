import assert from "node:assert/strict";
import test from "node:test";
import { assertServiceToken, LOCAL_DEV_TOKEN } from "../src/http/request.ts";
import { assertProductionPosture, readServicePosture } from "../src/production.ts";

const strong = "0123456789abcdef0123456789abcdef";

function productionEnv(overrides: NodeJS.ProcessEnv = {}): NodeJS.ProcessEnv {
  return {
    VFDIAG_PRODUCTION: "1",
    VFDIAG_SERVICE_TOKEN: strong,
    VFDIAG_LOCAL_ONLY: "0",
    VFDIAG_FUNNEL: "0",
    VFDIAG_SYNTHETIC_HOSTS: "",
    VFDIAG_EGRESS_FILTER: "1",
    VFDIAG_EGRESS_ALLOW: "none",
    ...overrides,
  };
}

test("production posture accepts an isolated token and rejects local or funnel settings", () => {
  assert.doesNotThrow(() => assertProductionPosture(productionEnv()));
  assert.equal(assertServiceToken(strong, { production: true }), strong);
  assert.throws(() => assertProductionPosture(productionEnv({ VFDIAG_LOCAL_ONLY: "1" })), /VFDIAG_LOCAL_ONLY/);
  assert.throws(() => assertProductionPosture(productionEnv({ VFDIAG_FUNNEL: "1" })), /Funnel/);
  assert.throws(() => assertProductionPosture(productionEnv({ VFDIAG_SYNTHETIC_HOSTS: "fixture-site" })), /白名单/);
  assert.throws(() => assertProductionPosture(productionEnv({ VFDIAG_EGRESS_FILTER: "0" })), /EGRESS_FILTER/);
  assert.throws(() => assertProductionPosture(productionEnv({ VFDIAG_EGRESS_ALLOW: "172.16.50.0/24" })), /测试子网/);
  assert.throws(() => assertProductionPosture(productionEnv({ VFDIAG_SERVICE_TOKEN: LOCAL_DEV_TOKEN })), /占位口令/);
  assert.throws(() => assertProductionPosture(productionEnv({ VFDIAG_SERVICE_TOKEN: "vfdiag-funnel-token-2026-11-23-independent" })), /示例凭据/);
  assert.throws(() => assertProductionPosture(productionEnv({ VFDIAG_QWEN_API_KEY: "authorized-model-key-value-not-live" })), /ALLOW_MODEL/);
  assert.throws(() => assertProductionPosture(productionEnv({ VFDIAG_ALLOW_MODEL: "1" })), /没有 VFDIAG_QWEN_API_KEY/);
  assert.doesNotThrow(() => assertProductionPosture(productionEnv({
    VFDIAG_ALLOW_MODEL: "1",
    VFDIAG_QWEN_API_KEY: "authorized-model-key-value-not-live",
  })));
  assert.throws(() => assertProductionPosture(productionEnv({ VFDIAG_PRINT_ORIGIN: "http://10.1.0.8" })), /同时配置/);
  assert.throws(() => assertProductionPosture(productionEnv({
    VFDIAG_PRINT_ORIGIN: "https://127.0.0.1",
    VFDIAG_RENDER_TOKEN: "render-token-independent-0123456789abcd",
  })), /本机或云元数据/);
  assert.throws(() => assertProductionPosture(productionEnv({
    VFDIAG_PRINT_ORIGIN: "https://print.example.test",
    VFDIAG_RENDER_TOKEN: strong,
  })), /独立于服务凭据/);
  assert.doesNotThrow(() => assertProductionPosture(productionEnv({
    VFDIAG_PRINT_ORIGIN: "https://print.example.test",
    VFDIAG_RENDER_TOKEN: "render-token-independent-0123456789abcd",
  })));
  assert.doesNotThrow(() => assertProductionPosture({ VFDIAG_PRODUCTION: "0", VFDIAG_SYNTHETIC_HOSTS: "fixture-site" }));
});

test("health posture describes the process without secrets", () => {
  const posture = readServicePosture(productionEnv({ VFDIAG_GIT_SHA: "abc123" }), 0);
  assert.deepEqual(posture, {
    mode: "production",
    egress_filter: true,
    synthetic_hosts: false,
    revision: "abc123",
  });
  assert.equal(JSON.stringify(posture).includes(strong), false);
});
