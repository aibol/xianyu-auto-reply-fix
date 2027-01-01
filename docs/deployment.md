# 部署与运行指南

> 返回：[README](../README.md) ｜ 相关：[配置说明](configuration.md) ｜ [常见问题](faq.md)

本页保存 README 中不适合展开的部署细节，README 只保留最短启动路径。

## 环境要求

- **Python**: 3.11+
- **Node.js**: 推荐 24.22.1+（24.x LTS）；也支持 22.23.4+（22.x）或 26.12.1+（26.x），用于 PyExecJS 和 Playwright 驱动
- **系统**: Windows / Linux / macOS
- **架构**: x86_64 (amd64) / ARM64 (aarch64)
- **Docker**: 20.10+（Docker 部署）
- **Docker Compose**: 2.0+（Docker 部署）
- **浏览器依赖**: Playwright Chromium（本地运行需要安装）
- **资源建议**: 建议 2GB+ 内存，预留 10GB+ 存储空间

## 部署前安全配置

`docker-compose.yml` 内置的默认管理员密码和 JWT 密钥仅用于本地初始化。正式或联网部署前，请在仓库根目录创建 `.env` 并至少设置：

```dotenv
ADMIN_PASSWORD=replace-with-a-strong-password
JWT_SECRET_KEY=replace-with-a-long-random-string
```

可以使用本地密码管理器或安全随机数工具生成密钥，例如：

```bash
openssl rand -hex 32
```

同时请注意：

- 首次登录后立即修改默认管理员密码。
- 不要将 `.env`、Cookie、Token、数据库、日志或备份提交到 Git。
- 默认 Compose 会映射 `5900` 和 `6080` 供 VNC/noVNC 使用，不要把这两个端口直接开放到公网。
- 对外提供 Web 管理界面时，请使用 HTTPS 反向代理、防火墙和访问控制。

## 方式一：使用部署脚本（推荐）

### Linux / macOS

```bash
git clone https://github.com/GuDong2003/xianyu-auto-reply-fix.git
cd xianyu-auto-reply-fix
chmod +x docker-deploy.sh
./docker-deploy.sh
```

脚本会自动检查依赖、创建目录、构建镜像并启动服务。Windows 批处理同样可以用 `build`、`start`、`status` 和 `logs` 子命令管理对应的 Compose 服务。原脚本在执行构建时沿用自己的缓存策略。

默认访问地址：

- `docker-compose.yml`：`http://localhost:9000`
- `docker-compose-cn.yml`：`http://localhost:8000`

### Windows

```cmd
git clone https://github.com/GuDong2003/xianyu-auto-reply-fix.git
cd xianyu-auto-reply-fix
docker-deploy.bat
```

默认访问地址：

- `docker-compose.yml`：`http://localhost:9000`
- `docker-compose-cn.yml`：`http://localhost:8000`

## 方式二：手动使用 Docker Compose

### 默认配置

```bash
git clone https://github.com/GuDong2003/xianyu-auto-reply-fix.git
cd xianyu-auto-reply-fix
docker compose up -d
```

修改业务源码、Dockerfile 或依赖文件后，用 `docker compose up -d --build` 重建。普通路径从镜像读取应用源码。

普通路径源码构建引用 Harbor 的 `harbor.aibol.com/library/python-playwright:3.11-pw1.64.0-bookworm`，目标平台为 `linux/amd64`。构建机需要能够访问并拉取该标签，私有仓库使用 Docker 已有的拉取权限。原部署脚本直接使用已有 Docker 配置。

运行时从部署目录只读挂载 `global_config.yml`，并持久化 `data/`、`logs/`、`backups/` 和 `static/uploads/`。启动前确认 `global_config.yml` 已存在且是文件。通过 `docker run` 直接运行镜像时，也要只读挂载该配置文件。迁移时保留原挂载目录，额外的浏览器状态及轨迹数据可以按需单独挂载。

访问：`http://localhost:9000`

### 国内构建配置

```bash
git clone https://github.com/GuDong2003/xianyu-auto-reply-fix.git
cd xianyu-auto-reply-fix
docker compose -f docker-compose-cn.yml up -d --build
```

访问：`http://localhost:8000`

### Aibol Windows 调度脚本

在 Docker Desktop Linux 容器模式下运行：

```powershell
.\deploy.ps1
```

- `dev` 使用构建缓存生成 `xianyu-auto:dev-latest`，仅启动本机开发服务。Web、VNC 和 noVNC 端口绑定 `127.0.0.1`。
- `master` 构建并发布 `harbor.aibol.com/xianyu/xianyu-auto:master-<Git短提交号>`。发布账号和密码取自仓库根目录 `.env` 的 `HARBOR_USERNAME` 与 `HARBOR_PASSWORD`。
- dev 可用 `-DevStateDirectory 'D:\Xianyu Dev State'` 指定包含 `global_config.yml` 的运行目录。`deploy.ps1` 调用 Compose 时会读取仓库根目录 `.env` 中的 `ADMIN_PASSWORD`、`JWT_SECRET_KEY` 等应用环境变量（首次建库生效，已有数据库不会被覆盖）。

### 更新 Node 和 Playwright

普通路径通过 `PLAYWRIGHT_BASE_IMAGE` 构建参数选用已发布的基础镜像。该镜像维护 Node、Playwright 和浏览器，应用构建同时校验基础镜像及安装后的 Playwright 版本与 `requirements.txt` 一致。国内路径仍由其 Dockerfile 的 `NODE_IMAGE` 参数选用兼容 Node 镜像。

从旧版本升级时，在相应 Compose 路径重新构建或拉取应用镜像，再重新创建容器。运行数据通过已有挂载目录保留。

```bash
docker compose build xianyu-app
docker compose up -d --no-build --force-recreate xianyu-app
```

## 方式三：本地运行

```bash
git clone https://github.com/GuDong2003/xianyu-auto-reply-fix.git
cd xianyu-auto-reply-fix

python -m venv venv
source venv/bin/activate  # Linux/macOS
# venv\Scripts\activate   # Windows

pip install --upgrade pip
pip install -r requirements.txt
export PLAYWRIGHT_NODEJS_PATH="$(command -v node)"  # Linux/macOS，使用已修复的 Node
playwright install chromium
# Linux 可能还需要：playwright install-deps chromium

python Start.py
```

访问：`http://localhost:8090`

> 启动程序会校验 Node.js 的安全版本，并让 Playwright 使用外部 Node。仅重新安装 Playwright 可能仍带入旧版内置 Node。Windows PowerShell 可使用 `$env:PLAYWRIGHT_NODEJS_PATH = (Get-Command node).Source`；显式指定的路径也会接受版本校验。

> 从旧环境更新时，升级依赖后执行 `python -m pip uninstall -y blackboxprotobuf protobuf`，移除旧版未使用的依赖链。消息解码使用项目内的 MessagePackDecoder，不依赖这两个包。

### 2026 年 10 月证书事件的更新要求

- 当前依赖固定 Playwright 1.64.0，更新 Python 包后需要重新执行 `python -m playwright install chromium`。
- Ubuntu 24.04 的 `ca-certificates` 至少更新到 `20260816ubuntu0.24.04.1`。系统 CA、Python certifi 和浏览器的信任库需要分别更新。
- 本项目浏览器上下文启用 HTTPS 证书验证。遇到证书错误时应修复对端证书链或本地信任库。
- 浏览器版本更新后，可使用 [eMudhra 专项检测页](https://emudhra.we-have-a-problem.com/#check) 核验。自动化浏览器的新配置可能没有撤销列表，仅更新浏览器二进制仍可能出现红色；应更新撤销组件或在浏览器信任库中明确禁用受影响的 emSign ECC Root CA - G3。
- Linux Chromium 的本地信任设置使用 NSS Shared DB；M146 起默认路径为 `~/.local/share/pki/nssdb`，已有 `~/.pki/nssdb` 时沿用旧路径。证书管理操作参见 [Chromium 官方说明](https://chromium.googlesource.com/chromium/src/+/HEAD/docs/linux/cert_management.md)。本机已按指纹核对并添加 G3 根的不信任记录。

## 架构与 CI

本地源码运行按 Python、Node 和浏览器的可用架构部署。普通 Compose 构建和 Aibol 调度脚本使用 `linux/amd64`。已有多架构脚本使用独立的国内 Dockerfile 路径。

GitHub Actions 仍引用普通 Dockerfile，工作流在 `main` 更新、手动触发或发布 Release 时构建镜像。启用此工作流的运行器需要能够拉取 Harbor 基础镜像。现有 `linux/arm64` 发布任务还需要兼容的基础镜像平台。官方 GHCR 发布入口可在对应仓库查看。Docker Hub 在维护者成功登录时同步发布。 [GitHub Packages](https://github.com/GuDong2003/xianyu-auto-reply-fix/pkgs/container/xianyu-auto-reply-fix)

## 访问地址

部署完成后，您可以通过以下方式访问系统：

| 场景 | Web 管理界面 | API 文档 | 健康检查 |
| --- | --- | --- | --- |
| Docker Compose 默认配置 | `http://localhost:9000` | `http://localhost:9000/docs` | `http://localhost:9000/health` |
| Docker Compose 国内配置 | `http://localhost:8000` | `http://localhost:8000/docs` | `http://localhost:8000/health` |
| 本地运行 | `http://localhost:8090` | `http://localhost:8090/docs` | `http://localhost:8090/health` |

首次初始化管理员账号：

- 用户名：`admin`
- 密码：优先使用环境变量 `ADMIN_PASSWORD`；若未设置，系统会在首次建库时自动生成 16 位随机强密码并打印到启动控制台 / `docker logs`（不写入日志文件，老库升级不受影响）。

> ⚠️ 首次登录后请尽快修改初始密码，生产环境建议在 `.env` 中预先设置独立的强密码。
