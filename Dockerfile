# OpenWorkBuddy 服务端镜像
#
#   构建 + 启动，一条命令：bash deploy.sh
#   手动：docker build -t openworkbuddy . && docker compose up -d
#
# ⚠️ 容器里的 agent 能执行 shell、能读写文件。容器本身是一层隔离，但请务必：
#    1. 端口只暴露给反向代理，别 -p 0.0.0.0:3800:3800 直接挂公网
#    2. 前面套 HTTPS（deploy.sh --domain 会自动配好 caddy）
#    3. 起来之后第一件事就是注册管理员账号——第一个注册的就是管理员，
#       空库对外挂着等于谁先访问谁是管理员

FROM node:20-bookworm-slim

# ========== 替换 Debian bookworm DEB822 APT 国内镜像源，兼容Docker20.10，不使用<<‑EOF heredoc语法 ==========
RUN printf 'Types: deb\nURIs: http://mirrors.tuna.tsinghua.edu.cn/debian\nSuites: bookworm bookworm-updates\nComponents: main contrib non-free non-free-firmware\n\nTypes: deb\nURIs: http://mirrors.tuna.tsinghua.edu.cn/debian-security\nSuites: bookworm-security\nComponents: main contrib non-free non-free-firmware\n' > /etc/apt/sources.list.d/debian.sources

# agent 常用的外部程序：
#   python3/python3-pip 跑技能脚本；git/curl 取东西；
#   fonts-noto-cjk 让生成的 Word/PPT 里中文不变方块；
#   bubblewrap 是 Linux 系统沙箱（src/platform/sandbox.js）：多人共用时成员命令没有它就不跑，不能删；
#   pandoc：ppt-master 处理 .doc/.odt/.rtf 等小众格式的备用解析器，不需要可删。
#
# ppt-builder 解析 .doc/.ppt/.wps 等旧格式才需要 LibreOffice(soffice)，体积约 400MB，
# 离线内网默认不装；需要时取消下面 libreoffice 那行注释（注意内网要先把 deb 包备齐）。
RUN apt-get update && apt-get install -y --no-install-recommends \
      python3 python3-pip ca-certificates git curl \
      fonts-noto-cjk bubblewrap pandoc \
    && rm -rf /var/lib/apt/lists/*
# 如需 ppt-builder 旧格式解析，在上面列表追加：libreoffice --no-install-recommends
# （建议只装 libreoffice-common + 对应组件，全量 libreoffice 约 400MB）

WORKDIR /app

# 先只拷 package*.json：只要依赖没变，下面这层 npm ci 就走缓存，
# 改一行业务代码重建只要几秒，不用重装几百个包。
COPY package*.json ./

# electron 是桌面壳，服务端用不上，跳过它那个上百 MB 的二进制下载
ENV ELECTRON_SKIP_BINARY_DOWNLOAD=1

# 设置npm淘宝镜像加速，解决内网环境npm ci卡死
RUN npm config set registry https://registry.npmmirror.com

# 用 ci 不用 install：install 会按 package.json 的 semver range 重新解析，同一个 commit
# 隔一个月 build 出来的镜像依赖版本就能不一样，线上出问题时「服务器上那个镜像」和本地对不上，
# 排查就没有基准了。ci 严格照 package-lock.json 装，跟 CI 流水线（release.yml 也是 npm ci）一致。
RUN npm ci --omit=dev

# 真正拷代码。哪些不拷见 .dockerignore——config.json、data/、workspace/
# 这些一律挡在外面，镜像层是只读快照，进去了就删不掉了。
COPY . .


# ============================================================================
# 自定义资源模板：本地准备好的自定义模板复制进镜像
# ============================================================================
COPY ./ppt-templates/ /app/ppt-templates/

# ============================================================================
# 技能01：ppt-master（本地预置，不再 git 拉取）
# 注意：.dockerignore 里已放开 skills/ppt-master/（见配套说明），否则这层 COPY 直接 not found。
# 依赖统一装进系统 site-packages（与 ppt-builder 共用一套），两条 requirements 版本下限兼容：
# 重叠包取高下限（PyYAML>=6.0、python-pptx>=0.6.21、openpyxl>=3.1、beautifulsoup4>=4.12），
# ppt-builder 的宽松下限（pyyaml>=5.4、openpyxl>=3.0、bs4>=4.9）自然被满足，不会互顶。
# ============================================================================
COPY ./skills/ppt-master /app/skills/ppt-master
RUN pip3 install --break-system-packages --no-cache-dir \
      -i https://pypi.tuna.tsinghua.edu.cn/simple \
      -r /app/skills/ppt-master/requirements.txt

# ============================================================================
# 技能02：ppt-builder（本地预置，不再 git 拉取）
# 依赖同上，统一装系统；run.py 直接用系统 python3 跑，SKILL.md 里的 `python run.py` 靠下方别名兜底。
# ============================================================================
COPY ./skills/ppt-builder /app/skills/ppt-builder
RUN pip3 install --break-system-packages --no-cache-dir \
      -i https://pypi.tuna.tsinghua.edu.cn/simple \
      -r /app/skills/ppt-builder/requirements.txt

# ============================================================================
# 技能03：anthropics-skil 集（本地预置，不再 git 拉取）
# ============================================================================
COPY ./skills/algorithmic-art /app/skills/algorithmic-art
COPY ./skills/brand-guidelines /app/skills/brand-guidelines
COPY ./skills/canvas-design /app/skills/canvas-design
COPY ./skills/frontend-design /app/skills/frontend-design
COPY ./skills/internal-comms /app/skills/internal-comms
COPY ./skills/mcp-builder /app/skills/mcp-builder
COPY ./skills/theme-factory /app/skills/theme-factory
COPY ./skills/webapp-testing /app/skills/webapp-testing
COPY ./skills/web-artifacts-builder /app/skills/web-artifacts-builder


# 给系统补一个 `python` 别名：ppt-builder 的 SKILL.md 命令写的是 `python <目录>/run.py`，
# bookworm-slim 只有 python3，没有 python。软链指向系统 python3，统一环境下直接能用。
RUN ln -sf /usr/bin/python3 /usr/local/bin/python

# ========== 环境变量 ==========
# 技能源码统一存放路径：/app/skills/
# 所有会被写的东西都落在 /data：config.json、账号、会话、成果文件、技能、备份。
# docker compose 把宿主机的 ./openworkbuddy-data 挂到这儿。
# 这里故意不写 VOLUME：写了的话每次重建容器都会多出一个匿名卷，
# 攒着占磁盘，还容易让人以为数据存在里面（其实挂载点被 docker compose 覆盖了）。
ENV NODE_ENV=production \
    HOST=0.0.0.0 \
    PORT=3800 \
    OPENWORKBUDDY_HOME=/data

RUN mkdir -p /data

# 拷贝启动脚本并赋予执行权限
COPY entrypoint.sh /entrypoint.sh
RUN chmod +x /entrypoint.sh

# 端口号
EXPOSE 3800

# 健康检查打的是不需要登录的 /api/auth/state。deploy.sh 靠它判断「真起来了」，
# compose 里的 caddy 也靠它决定什么时候开始转发。
HEALTHCHECK --interval=30s --timeout=5s --start-period=40s --retries=5 \
  CMD node -e "fetch('http://127.0.0.1:'+(process.env.PORT||3800)+'/api/auth/state').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))"

# 启动
CMD ["/entrypoint.sh"]
