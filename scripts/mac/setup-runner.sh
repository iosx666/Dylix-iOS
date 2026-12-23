#!/bin/bash
# 把当前 Mac 注册成 GitHub Actions 自托管 runner，标签固定为 xcode-27。
# 用法：./scripts/mac/setup-runner.sh <owner/repo> <registration-token> [runner-name]
# 令牌获取：仓库 Settings → Actions → Runners → New self-hosted runner（有效期 1 小时），
#           或 API POST /repos/{owner}/{repo}/actions/runners/registration-token。
set -euo pipefail

REPO="${1:-}"
TOKEN="${2:-}"
NAME="${3:-}"
VERSION="v2.339.1"
LABELS="xcode-27"

if [ -z "$REPO" ] || [ -z "$TOKEN" ]; then
  echo "用法: $0 <owner/repo> <registration-token> [runner-name]" >&2
  exit 1
fi

case "$(uname -m)" in
  arm64) ARCH="arm64" ;;
  x86_64) ARCH="x64" ;;
  *) echo "不支持的架构: $(uname -m)" >&2; exit 1 ;;
esac

DIR="$HOME/actions-runner-${REPO##*/}-xcode27"
mkdir -p "$DIR"
cd "$DIR"

if [ ! -f ./config.sh ]; then
  echo "下载 actions runner ${VERSION} (${ARCH})…"
  curl -fL -o runner.tar.gz \
    "https://github.com/actions/runner/releases/download/${VERSION}/actions-runner-osx-${ARCH}-${VERSION#v}.tar.gz"
  tar xzf runner.tar.gz
  rm -f runner.tar.gz
fi

if [ -f .runner ]; then
  echo "检测到已有配置，先移除"
  ./config.sh remove --token "$TOKEN" || true
fi

./config.sh --url "https://github.com/${REPO}" --token "$TOKEN" \
  --name "${NAME:-$(hostname)-xcode27}" --labels "$LABELS" \
  --work "_work" --unattended --replace

sudo ./svc.sh install
sudo ./svc.sh start
./svc.sh status || true

cat <<EOF

完成。
  runner 名称：${NAME:-$(hostname)-xcode27}
  标签：${LABELS}
  查看：https://github.com/${REPO}/settings/actions/runners

注意：公开仓库上的自托管 runner 只应服务于手动触发（workflow_dispatch）的工作流；
不要允许 fork 的 PR 触发 workflow，否则等同于把本机交给陌生代码执行。
EOF
