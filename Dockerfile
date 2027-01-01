ARG PLAYWRIGHT_BASE_IMAGE=harbor.aibol.com/library/python-playwright:3.11-pw1.64.0-bookworm
FROM ${PLAYWRIGHT_BASE_IMAGE}

# 设置标签信息
LABEL maintainer="GuDong2003"
LABEL version="2.1.0"
LABEL description="闲鱼管理系统 - GuDong2003 维护版本，支持多用户、多账号与自动化管理"
LABEL repository="https://github.com/GuDong2003/xianyu-auto-reply-fix"
LABEL license="仅供学习与研究使用，禁止商业用途"
LABEL author="GuDong2003"
LABEL build-date=""
LABEL vcs-ref=""

USER root
WORKDIR /app

# 设置环境变量
ENV PYTHONUNBUFFERED=1
ENV PYTHONDONTWRITEBYTECODE=1
ENV TZ=Asia/Shanghai
ENV DOCKER_ENV=true
ENV PLAYWRIGHT_BROWSERS_PATH=/ms-playwright
ENV PLAYWRIGHT_NODEJS_PATH=/usr/local/bin/node
ENV NODE_PATH=/usr/local/lib/node_modules

# 基础镜像提供浏览器及显示组件。业务依赖层只依赖清单。
COPY requirements.txt ./
RUN set -eu; \
    expected="$(sed -n 's/^playwright==\([^[:space:]#]*\).*/\1/p' requirements.txt)"; \
    test -n "$expected" || { echo 'requirements.txt must pin a Playwright version.' >&2; exit 1; }; \
    check_playwright() { \
        actual="$(python -c 'from importlib.metadata import version; print(version("playwright"))' 2>/dev/null)" || actual=missing; \
        if [ "$actual" != "$expected" ]; then \
            printf 'Playwright version mismatch (%s): expected %s, found %s\n' "$1" "$expected" "$actual" >&2; \
            exit 1; \
        fi; \
    }; \
    check_playwright 'base image'; \
    pip install --no-cache-dir --upgrade pip -i https://repo.huaweicloud.com/repository/pypi/simple/; \
    pip install --no-cache-dir -r requirements.txt -i https://repo.huaweicloud.com/repository/pypi/simple/; \
    check_playwright 'installed dependencies'

COPY . .
RUN python -c "from utils.node_runtime import configure_playwright_node; configure_playwright_node()" && \
    ln -snf "/usr/share/zoneinfo/$TZ" /etc/localtime && \
    printf '%s\n' "$TZ" > /etc/timezone && \
    printf 'ulimit -c 0\n' >> /etc/profile && \
    mkdir -p /app/logs /app/data /app/backups /app/static/uploads/images && \
    chmod 750 /app/logs /app/data /app/backups /app/static/uploads /app/static/uploads/images && \
    sed -i 's/\r$//' /app/entrypoint.sh /app/debug-xvfb.sh && \
    chmod 755 /app/entrypoint.sh /app/debug-xvfb.sh

EXPOSE 8090 6080

HEALTHCHECK --interval=30s --timeout=10s --start-period=5s --retries=3 \
    CMD curl -f http://localhost:8090/health || exit 1

CMD ["/app/entrypoint.sh"]
