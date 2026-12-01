import { assertServiceToken, LOCAL_DEV_TOKEN } from "./http/request.ts";

export const PRODUCTION_EGRESS_ALLOW = "none";
export const LOCAL_FIXTURE_EGRESS_ALLOW = "172.16.50.0/24";

const PUBLISHED_SERVICE_TOKENS = new Set([
  LOCAL_DEV_TOKEN,
  "local-test-token-value",
  "remote-random-token-value",
  "vfdiag-funnel-token-2026-11-23-independent",
  "render-token-at-least-32-characters",
  "wrong-token-value-not-the-real-one",
]);

export type ServicePosture = {
  mode: "production" | "funnel" | "local";
  egress_filter: boolean;
  synthetic_hosts: boolean;
  revision: string;
};

export function assertProductionPosture(env: NodeJS.ProcessEnv): void {
  if (env.VFDIAG_PRODUCTION !== "1") return;
  if (env.VFDIAG_LOCAL_ONLY === "1") {
    throw new Error("生产环境不能设置 VFDIAG_LOCAL_ONLY=1。");
  }
  if (env.VFDIAG_FUNNEL === "1") {
    throw new Error("生产环境不能设置 VFDIAG_FUNNEL=1。Funnel 只属于个人电脑测试入口。");
  }
  if ((env.VFDIAG_SYNTHETIC_HOSTS ?? "").trim() !== "") {
    throw new Error("生产环境不能设置合成测试目标白名单。");
  }
  if (env.VFDIAG_EGRESS_FILTER !== "1") {
    throw new Error("生产环境必须开启 VFDIAG_EGRESS_FILTER=1。");
  }
  if ((env.VFDIAG_EGRESS_ALLOW ?? "").trim() !== PRODUCTION_EGRESS_ALLOW) {
    throw new Error("生产环境的出站放行必须是 none，不能沿用测试子网。");
  }
  const token = assertServiceToken(env.VFDIAG_SERVICE_TOKEN, { production: true });
  if (PUBLISHED_SERVICE_TOKENS.has(token)) {
    throw new Error("生产环境不能使用仓库里出现过的示例凭据。");
  }
}

export function readServicePosture(env: NodeJS.ProcessEnv, syntheticHostCount: number): ServicePosture {
  const production = env.VFDIAG_PRODUCTION === "1";
  const funnel = env.VFDIAG_FUNNEL === "1";
  return {
    mode: production ? "production" : funnel ? "funnel" : "local",
    egress_filter: env.VFDIAG_EGRESS_FILTER === "1",
    synthetic_hosts: syntheticHostCount > 0,
    revision: env.VFDIAG_GIT_SHA?.trim() || "unknown",
  };
}
