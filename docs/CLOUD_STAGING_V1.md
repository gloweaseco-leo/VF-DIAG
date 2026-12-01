# VF-DIAG 云端预备 V1

**状态：广州主机上的云端暂存验收为 `CLOUD_STAGING_VERIFIED`。这只表示 Worker 已在独立服务器上通过合成验收，不表示公众诊断服务已开放。**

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

这些参数不含任何密钥。VF 端尚未切换，DNS 保持不变。

| 参数 | 值 |
| --- | --- |
| 调用方 | 只允许未来同地域 VF 服务器的内网来源。浏览器不直连 |
| 协议 | HTTPS。边缘绑定 VFD 内网地址的 `4443`，反代容器内 `worker:8787` |
| 路径 | `GET /v1/health`；`POST /v1/jobs`；`GET /v1/jobs/{job_ref}`；`POST /v1/jobs/{job_ref}/cancel`；`GET /v1/jobs/{job_ref}/report`；`GET /v1/jobs/{job_ref}/commercial-report`；`GET /v1/jobs/{job_ref}/pdf`；工件 `html`、`json` 或 `pdf` |
| 契约 | 技术报告 `vfdiag.website-diagnosis.v1`。商业报告 `vfdiag.commercial-report.v1` |
| 鉴权 | `Authorization: Bearer`。值是服务器上单独生成的 `VFDIAG_SERVICE_TOKEN`，与 Preview / Funnel 不是同一枚 |
| 并发 | 同时只有一个未结束任务。多余请求返回 `429 JOB_CAPACITY` |
| 保留 | 7 天后工件删除，状态返回 `410` |
| 模型 | 密钥为空。写入密钥时必须同时有 `VFDIAG_ALLOW_MODEL=1`，否则进程拒绝启动。费用上限仍是 6 / 30 / 500 元 |
| PDF | 打印源和打印凭据必须同时配置。源必须是 HTTPS，凭据与服务 Token 分开。未获准前保持为空，在线技术报告仍可返回 |
| 超时 | 单次扫描墙钟 180 秒。模型调用单独 1800 秒。BFF 的等待时间要覆盖轮询，而不是只给一次短请求 |
| 网络 | 安全组不开放 8787。内网边缘只绑定 VPC 地址的 4443，防火墙只放行 `10.1.0.0/22`。不改 DNS，不把 veyfront.com 指过来 |

## 7. 广州主机验收

2026-12-01 在腾讯云广州三区的新机器上完成部署。公网地址 `1.12.231.39`，内网地址 `10.1.0.17/22`，实例 `ins-osnqah40`。系统是 Ubuntu 26.04 LTS，内核 `7.0.0-30-generic`，2 核，内存 7.5GiB，系统盘 79G。SSH 账号是 `ubuntu`。主机没有网站、宝塔或原有 Worker。Docker Engine 29.10.1，Compose v5.8.1。

运行版本是提交 `4901fd5e3b5a2b096d70254bf31d62a124924ada`。当前镜像 `sha256:a31906b000ecc855daba4f2c79b4643398586e731fdc6b68ed3163524dab57fd`。SiteOne 为 v2.5.1，构建日志中的 tarball 校验结果是 `bd96b9502563aea2581fc248625871e69b60d7f1bb68a484f226c551c73706fd  /tmp/siteone.tar.gz: OK`。容器内版本输出为 `2.5.1.20260627`。

生产健康检查为 `mode=production`、无合成白名单、出站过滤开启。8787 没有宿主机映射。从操作电脑探测，22 端口可达，80、443、8787 的 TCP 连接不成功。防火墙拒绝 8787。重启策略是 `unless-stopped`。

合成验收在独立项目里通过，整段 16.3 秒，其中扫描 5.0 秒。报告 200，产品和联系观察都是 `OBSERVED`。鉴权失败为 401，私网和云元数据被拒绝，第二个并发任务为 `429 JOB_CAPACITY`，重定向为 `UNSAFE_OFFHOST`，付费模型为 `MODEL_NOT_AUTHORIZED`。容器重启后报告仍在，被打断的任务原因是 `WORKER_RESTARTED`。合成卷的备份清空再恢复后，报告重新可读。采样峰值约 93MiB，CPU 约 40%。验收后主机可用内存约 6.7GiB，磁盘占用 8.7G。这次没有生成 PDF。

生产卷备份写到 `/var/backups/vfdiag/vfdiag-20261201T134004Z.tgz`，权限 600。随后用回滚脚本按记录的提交重新创建容器，健康检查恢复。Buildx 再次构建同一标签后，原先记录的 manifest id 已不在本地镜像库；脚本改为使用带有相同 revision 标签的镜像，并把清单改成仍可解析的 id。宿主机重启后，Docker 和采样计时器自行启动，Worker 健康，8787 仍未监听。

这次会话没有关闭个人电脑。Worker 只运行在这台云服务器上，不依赖个人电脑上的 Docker 或 Funnel。本地其他项目容器没有被停止。

2 核 8G 完成了这次不含 PDF 的单任务合成验收，余量充足。更长的客户站扫描仍受容器 1.5 CPU、3G 内存和 180 秒墙钟限制。

## 8. 构建依赖与校验

广州主机上的实测：

| 依赖 | 结果 | 校验 |
| --- | --- | --- |
| `deb.debian.org` | 可达，包下载约 16KB/s | 未改用它做最终构建 |
| `mirrors.tencentyun.com/debian` | 约 8MB/s，已用于本次构建 | 源条目仍指向 Debian 官方钥匙环 `Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg`，没有关闭签名 |
| GitHub 上的 SiteOne v2.5.1 压缩包 | 可达，约 18KB/s，最终下完 | Dockerfile 里的 SHA256 校验保持原值，构建输出 `OK` |
| `registry-1.docker.io` | DNS 结果不能连上 Docker Hub | 通过 `mirror.ccs.tencentyun.com` 拉取，Node 镜像 digest `sha256:f3690d9da7fcdea20facb2f14f08cbd0f6e442164d8b4bae44f11e850597b48f`，Alpine `3.20.3` digest `sha256:1e42bbe2508154c9126d48c2b8a75420c3544343bf86fd041fb7527e017a4b4a` |
| `ghcr.io` | 可达 | 本轮镜像没有从这里拉取 |

`VFDIAG_APT_MIRROR` 只在构建时替换 Debian 源地址，默认仍是官方源。它不进入容器的运行环境，也不替换 SiteOne 的下载地址或哈希。

## 9. 后续 CI/CD

后续标准路径是：CI 在能够稳定访问 GitHub 和 Debian 官方源的环境里预构建镜像，保留 apt 签名和 SiteOne SHA256 校验，把镜像推到国内镜像仓库；生产服务器只按 digest 拉取并部署。这样广州主机不再现拉海外构建依赖。

本轮不新建镜像仓库，不购买额外云资源，也不把现有部署改成那条路径。

## 10. 尚未切换

- 内网证书已经生成，边缘只监听 `10.1.0.17:4443`。VF 来源地址和正式连接都还没有切换。不要开放 8787，也不要把 veyfront.com 指到这台机器。
- HTTPS 扫描过程中的 DNS 重绑定仍靠准入时的混合地址检查和容器出站过滤。验收确认了元数据和测试子网被拒绝；没有架设可控 DNS。
- 个人电脑没有在验收时关机。云端进程不挂在这台电脑上，服务器重启后 Worker 自己恢复。

## 11. P0-C03 内网接入、商业报告与退出方案

VF 的 2 核 4G 服务器已续费。ICP 备案仍在审核。VEYFRONT 预览分支尚未获准合并。因此本阶段只在 VFD 服务器上准备接入，不改 VEYFRONT，不改 DNS，不做 VF 端联调，也不开放公网诊断。

内网 HTTPS 由 `ops/cloud/prepare-internal-https.sh` 启动。它生成只含本机内网地址和 `vfdiag.internal` 的证书，把 Caddy `4443` 绑到 `10.x` 地址，并让防火墙只接受 `10.1.0.0/22`。8787 仍然不发布。证书私钥留在服务器 `/var/lib/vfdiag-deploy/certs`，不进入仓库。

商业报告和 PDF 不再被 Compose 强制写成空字符串，改由 `.env.production` 提供。当前文件保持为空，所以不会调用模型，也不会请求打印页。费用上限仍由 Compose 固定。合成验收栈继续强制清空模型密钥。

镜像回滚仍用 `ops/cloud/rollback.sh`。一次新的部署会先把正在运行的清单复制为 `previous.json`。Buildx 替换同一标签后，脚本使用 revision 一致的镜像标签，不重新构建。

旧 Worker 退出留到 VF 正式切换获准之后，本阶段不执行：

1. 保持个人电脑上的本地 Worker 和 Funnel 继续运行。
2. VF 从自己的内网地址访问 `https://<VFD 内网地址>:4443`，校验证书指纹，并使用独立的生产 Bearer Token。
3. 确认新任务只进入云端后，停止本地 Worker 接受新任务，等待唯一的在途任务结束，备份本地数据卷，再停止本地 Compose。Funnel 在备份确认后关闭。
4. 切换失败时，VF 继续使用原来的入口。云端用上一份镜像清单回滚，不改 DNS。

2026-12-01 在同一台广州主机上完成准备，没有重跑已经通过的合成任务链。

- 运行镜像 `sha256:61ba386c1f38513cb497807359879b71d567755ea77568bdd6efa43a103215ec`，revision `66061fa086d5589f777a545c17ddf8447dca62d9`。Worker 健康，`8787` 没有宿主机映射。
- 回滚清单 `previous.json` 指向此前验收镜像 `sha256:a31906b000ecc855daba4f2c79b4643398586e731fdc6b68ed3163524dab57fd`，revision `4901fd5e3b5a2b096d70254bf31d62a124924ada`。两枚镜像在本机都能解析。本轮没有执行回滚。
- 边缘容器把 `4443` 绑在 `10.1.0.17`。防火墙只有一条 `4443/tcp ALLOW 10.1.0.0/22`。从操作电脑探测公网 `1.12.231.39:4443`，TCP 连接失败。
- 证书指纹 `SHA256:36:C0:59:65:F2:77:79:56:B3:F9:3F:EB:7C:69:C6:D5:01:49:A4:1D:26:A4:08:C4:C7:1E:6B:69:82:9D:8C:53`。用这张证书访问 `https://10.1.0.17:4443/v1/health` 返回 `status=ok`，姿态是 `production`，出站过滤开启，没有合成白名单。
- 模型密钥、打印源、打印凭据和访问保护绕过值长度都是 0。费用上限仍是 6 / 30 / 500 元。没有调用付费模型。
- 本地 Worker 没有停止。DNS、VEYFRONT 和 ICP 状态都没有改。

## 12. 开发机上的较早验收

2026-12-01 在开发机 Docker 上先跑通 `ops/cloud/verify-synthetic.sh`。广州主机的结果以第 7 节为准。

- 单元测试 62 项通过。
- 生产姿态容器健康检查为 `mode=production`、无合成白名单、出站过滤开启。8787 没有宿主机映射。重启策略是 `unless-stopped`。
- 生产容器拒绝测试子网放行、合成白名单、Funnel 开关、本地占位口令和仓库里的示例凭据。
- 以非 root 身份探测时，云元数据、回环、RFC1918、`172.16.50.2`、CGNAT、IPv4 映射地址和 `198.18.0.1` 都未连通。`https://example.com/` 返回 200，说明公网出站仍可用。合成网络里的 `fixture-site` 返回 200，旧测试子网仍然被拒绝。
- 合成任务链：鉴权失败为 401；私网和腾讯云元数据主机名被拒绝；并发第二个任务为 `429 JOB_CAPACITY`；合成扫描 14.1 秒完成，产品和联系观察都是 `OBSERVED`；重定向被记为 `UNSAFE_OFFHOST`，没有发布元数据正文；付费模型原因为 `MODEL_NOT_AUTHORIZED`。
- 容器重启后已完成报告仍可读取。重启打断的任务原因是 `WORKER_RESTARTED`。备份后清掉数据卷再恢复，报告重新可读。
- 合成 Worker 采样峰值约 102MiB / 3GiB，CPU 峰值约 86%。这次没有调用浏览器打印。
- 验收使用独立项目名，结束时已删除临时容器和卷。当时 Docker 里原有的其他项目容器仍在运行。本地 VF-DIAG Worker 这次本来就没有在跑，脚本也没有去启动或关闭它。

镜像 ID：`sha256:80be207adc1e2e12b7701f9af89d3350ea3092dea4cd32f8e9fab8a7f7b7bb92`。构建时 HEAD 是 `76878a5b1317a4df3a49706a839467770efc6b3d`。SiteOne 仍是 v2.5.1。
