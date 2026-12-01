# VF-DIAG 云端预备 V1

**状态：流程和安全闸门已进入仓库。没有广州主机的登录与实测之前，不得记为 `CLOUD_STAGING_VERIFIED`，也不得当作公众诊断服务已开放。**

本文件只描述 VF-DIAG 自己的云端 Worker。它不修改 VEYFRONT、不改域名、不切换现有正式连接，也不关闭个人电脑上的本地 Worker。

## 1. 目标形态

规划中的 Worker 跑在腾讯云广州、与未来 VF 官网同地域的独立 Ubuntu 服务器上。基线脚本接受 24.04 和实际购买到的 26.04 LTS。建议规格是 2 核 8G；是否够用以这台机器的实测为准。

```text
未来 VF 官网（同地域，另一台机器）
        |
        | 仅内网 HTTPS，本轮不启用
        v
Caddy :4443  --docker 网络-->  worker:8787
                                 |
                                 | 持久卷 vfdiag-production-data
                                 v
                              任务与报告
```

本轮实际启动的只有 `worker`。8787 不映射到宿主机。内网 HTTPS 文件 `docker-compose.production.internal.yml` 不由部署脚本加载。

## 2. 与本地 / Funnel 的隔离

| 项目 | 本地与 Funnel | 云端生产 | 合成验收 |
| --- | --- | --- | --- |
| Compose | `docker-compose.yml`，可再叠 `synthetic` 与 `funnel` | `docker-compose.production.yml` | `docker-compose.cloud-synthetic.yml` |
| 项目名 | `vf-diag` | `vfdiag-production` | `vfdiag-cloud-synthetic` |
| 宿主机端口 | `127.0.0.1:8787` | 不发布 | 不发布 |
| 凭据 | `.env`，Funnel 可另发 | `.env.production`，`npm run issue-production-token` | 验收脚本临时生成，用完删除 |
| 模式 | `VFDIAG_LOCAL_ONLY` 或 `VFDIAG_FUNNEL` | `VFDIAG_PRODUCTION=1`，拒绝前两者 | 明确不是生产 |
| 合成白名单 | 仅合成叠加层允许 `fixture-site` | 强制为空 | 只允许 `fixture-site` |
| 出站额外放行 | Funnel 显式放行 `172.16.50.0/24` | 强制 `none` | 只放行 `172.16.88.0/24` |
| 付费模型 | 本地自行决定 | Compose 把密钥强制置空 | 强制置空 |

生产进程若带上本地口令、仓库里出现过的示例凭据、Funnel 开关、合成白名单，或把出站放行设成测试子网，会在入口脚本和 Node 启动时退出。

## 3. 版本与运行边界

- 镜像标签是 `vfdiag-worker:<git sha>`，标签里同时写入 SiteOne v2.5.1 与其 tarball SHA-256。
- 构建默认仍使用 `deb.debian.org`。广州主机访问该地址只有约 16KB/s，部署时设置 `VFDIAG_APT_MIRROR=http://mirrors.tencentyun.com/debian`。这个变量不会写入镜像的运行配置。
- 契约仍是 `vfdiag.website-diagnosis.v1`。报告投影、7 天保留、单任务并发、模型费用上限都没有改产品含义。
- 费用上限固定为单站 6 元、上海自然日 30 元、自然月 500 元。
- 容器上限是 1.5 CPU、3G 内存、512 个进程。给 2 核 8G 的系统留出余量。
- 重启策略是 `unless-stopped`。未完成的任务在启动时记为 `WORKER_RESTARTED`，不沿用半次扫描。
- 日志按单文件 10MB、保留 5 个轮转。宿主机另外用 logrotate 和每 5 分钟一次的资源采样。

## 4. 安全边界

应用层拒绝私网、回环、链路本地、CGNAT、云元数据地址和 `metadata.tencentyun.com`。腾讯云元数据 `169.254.0.23`、常见云元数据 `169.254.169.254`、阿里云元数据 `100.100.100.200` 都落在既有网段里。混合 DNS 答案在任务开始前会被拒绝。

SiteOne v2.5.1 对 HTTPS 不能用 `--resolve` 钉死地址，否则握手失败。生产环境因此必须开容器出站过滤：私网、元数据、测试子网和基准网段在连接时被拒绝，公网仍可访问。这是第二层，不是把产品改成另一套扫描器。

宿主机基线脚本适用于 Ubuntu 24.04 和 26.04。它安装 Docker Engine 稳定通道和 Compose 插件，打开安全更新，限制 Docker 日志，并用防火墙拒绝 8787。已有 SSH 公钥时才关闭密码登录。它不安装宝塔、不安装面板、不开放 80/443。

## 5. 服务器上的操作顺序

1. 用管理员密钥登录，克隆已审查的提交。不要把个人电脑的 `.env` 复制上去。
2. `sudo ops/cloud/bootstrap-ubuntu.sh`
3. 在服务器仓库里执行 `npm run issue-production-token`。脚本只写 `.env.production`，不打印凭据，也不改本地 `.env`。
4. `ops/cloud/deploy.sh` 构建当前提交、记录镜像 ID，并确认 8787 没有被发布。
5. 需要回退时执行 `ops/cloud/rollback.sh`。它只重新启动上一份已记录的镜像，不重新构建。
6. `ops/cloud/backup.sh` 把数据卷打成仅 root 可读的压缩包，保留最近 14 份。恢复必须同时设置 `BACKUP` 和 `VFDIAG_RESTORE_CONFIRM=yes`。
7. 合成链验收执行 `ops/cloud/verify-synthetic.sh`。它使用另一套项目、网络和卷，不扫描真实客户网站，也不调用付费模型。

部署脚本拒绝工作区里有未提交改动，也拒绝生产凭据与本地 `.env` 相同，或生产文件里写了模型密钥。本轮不调用付费模型。

## 6. 后续 VF 内网接入参数

这些参数不含任何密钥。本轮没有内网地址、证书和放行来源，不能直接配置到 VF。

| 参数 | 值 |
| --- | --- |
| 调用方 | 只允许未来同地域 VF 服务器的内网来源。浏览器不直连 |
| 协议 | HTTPS。边缘容器监听容器内 `4443`，反代 `worker:8787` |
| 路径 | `GET /v1/health`；`POST /v1/jobs`；`GET /v1/jobs/{job_ref}`；`POST /v1/jobs/{job_ref}/cancel`；`GET /v1/jobs/{job_ref}/report`；工件 `html` 或 `json` |
| 契约 | `contract_version=vfdiag.website-diagnosis.v1` |
| 鉴权 | `Authorization: Bearer`。值是服务器上单独生成的 `VFDIAG_SERVICE_TOKEN`，与 Preview / Funnel 不是同一枚 |
| 并发 | 同时只有一个未结束任务。多余请求返回 `429 JOB_CAPACITY` |
| 保留 | 7 天后工件删除，状态返回 `410` |
| 模型 | 本轮关闭。扫描授权不会调用模型。费用上限保持 6 / 30 / 500 元 |
| PDF | 本轮不设置 `VFDIAG_PRINT_ORIGIN` 与 `VFDIAG_RENDER_TOKEN`，在线技术报告仍可返回 |
| 超时 | 单次扫描墙钟 180 秒。BFF 的等待时间要覆盖轮询，而不是只给一次短请求 |
| 网络 | 安全组不开放 8787。将来只允许 VF 内网来源访问边缘端口，并单独批准后再启用 `internal-https` |

## 7. 本机已经完成的验收

2026-12-01 在开发机 Docker 上跑通 `ops/cloud/verify-synthetic.sh`。这不是广州主机的结果，不能代替 `CLOUD_STAGING_VERIFIED`。

- 单元测试 62 项通过。
- 生产姿态容器健康检查为 `mode=production`、无合成白名单、出站过滤开启。8787 没有宿主机映射。重启策略是 `unless-stopped`。
- 生产容器拒绝测试子网放行、合成白名单、Funnel 开关、本地占位口令和仓库里的示例凭据。
- 以非 root 身份探测时，云元数据、回环、RFC1918、`172.16.50.2`、CGNAT、IPv4 映射地址和 `198.18.0.1` 都未连通。`https://example.com/` 返回 200，说明公网出站仍可用。合成网络里的 `fixture-site` 返回 200，旧测试子网仍然被拒绝。
- 合成任务链：鉴权失败为 401；私网和腾讯云元数据主机名被拒绝；并发第二个任务为 `429 JOB_CAPACITY`；合成扫描 14.1 秒完成，产品和联系观察都是 `OBSERVED`；重定向被记为 `UNSAFE_OFFHOST`，没有发布元数据正文；付费模型原因为 `MODEL_NOT_AUTHORIZED`。
- 容器重启后已完成报告仍可读取。重启打断的任务原因是 `WORKER_RESTARTED`。备份后清掉数据卷再恢复，报告重新可读。
- 合成 Worker 采样峰值约 102MiB / 3GiB，CPU 峰值约 86%。这次没有调用浏览器打印。
- 验收使用独立项目名，结束时已删除临时容器和卷。当时 Docker 里原有的其他项目容器仍在运行。本地 VF-DIAG Worker 这次本来就没有在跑，脚本也没有去启动或关闭它。

镜像 ID：`sha256:80be207adc1e2e12b7701f9af89d3350ea3092dea4cd32f8e9fab8a7f7b7bb92`。构建时 HEAD 是 `76878a5b1317a4df3a49706a839467770efc6b3d`，工作区含本轮尚未提交的云端改动。SiteOne 仍是 v2.5.1。

## 8. 尚未完成

- 仓库和本机都没有这台广州服务器的地址、SSH 密钥或控制台权限。因此没有那台机器的 CPU、内存、磁盘、系统重启，以及个人电脑关闭后云端仍独立运行的证据。
- 2 核 8G 是否够用，要等同一套合成验收在目标机器上的采样。本机峰值只说明一次不含 PDF 的合成扫描远低于 3G 上限，不能外推成正式客户站或打印任务的结论。
- 内网证书、VF 来源地址和正式切换都不在本轮。
- HTTPS 扫描过程中的 DNS 重绑定仍靠出站过滤兜底。验收证明了过滤拒绝元数据和测试子网；没有架设可控 DNS，所以没有做一次真实重绑定实验。
