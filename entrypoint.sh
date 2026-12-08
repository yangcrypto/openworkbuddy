#!/bin/bash
set -e

# 资源库目录
mkdir -p /data/data/library

# 将模板目录移动到资料库目录下
DEST="/data/data/library/ppt-templates"
SRC="/app/ppt-templates"

if [ ! -d "$DEST" ] && [ -d "$SRC" ]; then
    mv "$SRC" "$DEST"
fi

exec node server.js
