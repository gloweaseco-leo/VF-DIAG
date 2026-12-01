import { qwenEndpoint } from "./commercial/qwen.ts";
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
  assertProductionCapabilities(env, token);
}

function assertProductionCapabilities(env: NodeJS.ProcessEnv, serviceToken: string): void {
  const qwen = (env.VFDIAG_QWEN_API_KEY ?? "").trim();
  const allowed = env.VFDIAG_ALLOW_MODEL === "1";
  if (qwen && !allowed) {
    throw new Error("生产环境写入模型密钥时必须同时设置 VFDIAG_ALLOW_MODEL=1。未授权时不得调用付费模型。");
  }
  if (!qwen && allowed) {
    throw new Error("已设置 VFDIAG_ALLOW_MODEL=1，但没有 VFDIAG_QWEN_API_KEY。");
  }
  if (qwen) {
    if (qwen.length < 24 || qwen === serviceToken || PUBLISHED_SERVICE_TOKENS.has(qwen)) {
      throw new Error("生产环境的模型密钥无效，或与服务凭据相同。");
    }
    const base = (env.VFDIAG_QWEN_BASE_URL ?? "").trim();
    if (base) qwenEndpoint(base);
  }
  const origin = (env.VFDIAG_PRINT_ORIGIN ?? "").trim();
  const render = (env.VFDIAG_RENDER_TOKEN ?? "").trim();
  if (!origin && !render) return;
  if (!origin || !render) {
    throw new Error("生产环境的打印源和打印凭据必须同时配置，或者同时留空。");
  }
  let printed: URL;
  try {
    printed = new URL(origin);
  } catch {
    throw new Error("生产环境的打印源不是合法地址。");
  }
  const host = printed.hostname.toLowerCase();
  if (printed.protocol !== "https:" || printed.username || printed.password || printed.search || printed.hash) {
    throw new Error("生产环境的打印源必须是不带凭据的 HTTPS 地址。");
  }
  if (host === "localhost" || host === "127.0.0.1" || host === "::1" || host === "metadata.tencentyun.com" || host.endsWith(".tencentyun.com")) {
    throw new Error("生产环境的打印源不能指向本机或云元数据。");
  }
  if (render.length < 32 || render === serviceToken || render === qwen || PUBLISHED_SERVICE_TOKENS.has(render)) {
    throw new Error("生产环境的打印凭据必须独立于服务凭据和模型密钥，且不能使用示例值。");
  }
  const bypass = (env.VFDIAG_VERCEL_PROTECTION_BYPASS ?? "").trim();
  if (bypass && (bypass.length < 32 || bypass === serviceToken || bypass === render)) {
    throw new Error("访问保护绕过值至少 32 位，并且不能复用服务凭据或打印凭据。");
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
