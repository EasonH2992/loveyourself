#!/bin/bash
# ============================================
# mitmproxy + Tailscale exit node 啟動腳本
# 這支腳本要在 VM 的「主機系統」上跑（不是 docker 容器內），
# 因為 exit node 宣告跟 iptables 轉發規則都要在主機網路層設定。
# ============================================

set -e
cd "$(dirname "$0")"

if [ ! -f .env ]; then
    echo "[ERROR] 找不到 .env，請先複製 .env.example 成 .env"
    exit 1
fi
set -a
. ./.env
set +a

# WEB_PASSWORD 不需要使用者知道或填寫，留空就自動產生一組隨機密碼寫回 .env
if [ -z "$WEB_PASSWORD" ]; then
    WEB_PASSWORD=$(openssl rand -hex 12)
    sed -i "s/^WEB_PASSWORD=.*/WEB_PASSWORD=${WEB_PASSWORD}/" .env
    export WEB_PASSWORD
fi

echo "=== 1. 安裝 / 確認 Tailscale ==="
if ! command -v tailscale &> /dev/null; then
    curl -fsSL https://tailscale.com/install.sh | sh
fi

echo ""
echo "=== 2. 開啟 IP forwarding（exit node 必要條件）==="
sysctl -w net.ipv4.ip_forward=1
sysctl -w net.ipv6.conf.all.forwarding=1 2>/dev/null || true

echo ""
echo "=== 3. 把這台機器宣告成 Tailscale exit node ==="
tailscale up --advertise-exit-node --accept-dns=false

echo ""
echo "=== 3b. 嘗試自動核准這台機器的 Exit Node 權限 ==="
AUTO_APPROVED=""
DEVICE_ID=$(tailscale status --json 2>/dev/null | python3 -c 'import json,sys; print(json.load(sys.stdin)["Self"]["ID"])' 2>/dev/null || true)

if [ -n "$TAILSCALE_API_KEY" ] && [ -n "$DEVICE_ID" ]; then
    HTTP_CODE=$(curl -s -o /dev/null -w "%{http_code}" -u "${TAILSCALE_API_KEY}:" \
        -X POST "https://api.tailscale.com/api/v2/device/${DEVICE_ID}/routes" \
        -H "Content-Type: application/json" \
        --data '{"routes": ["0.0.0.0/0", "::/0"]}')
    if [ "$HTTP_CODE" = "200" ]; then
        echo "[OK] 已用 API 自動核准 Exit Node 權限"
        AUTO_APPROVED="1"
    else
        echo "[WARN] 自動核准失敗（HTTP ${HTTP_CODE}），請改用下面的手動步驟"
    fi
fi

if [ -z "$AUTO_APPROVED" ]; then
    echo "[提醒] 還需要手動核准一次（只有帳號 Owner/Admin 能做）："
    echo "       1. 去 https://login.tailscale.com/admin/machines"
    echo "       2. 找到這台機器，開啟它的 Exit Node 權限（Edit route settings）"
    echo "       以後想讓這一步自動化：去 https://login.tailscale.com/admin/settings/keys"
    echo "       建立一個 API access token，填進 .env 的 TAILSCALE_API_KEY 再重跑一次這支腳本。"
fi

echo ""
echo "=== 4. 設定 iptables，把 tailscale0 進來的流量轉給 mitmproxy ==="
# mitmproxy transparent 模式預設監聽 8080（host network mode，容器直接看主機 port）
iptables -t nat -C PREROUTING -i tailscale0 -p tcp --dport 80 -j REDIRECT --to-port 8080 2>/dev/null || \
    iptables -t nat -A PREROUTING -i tailscale0 -p tcp --dport 80 -j REDIRECT --to-port 8080
iptables -t nat -C PREROUTING -i tailscale0 -p tcp --dport 443 -j REDIRECT --to-port 8080 2>/dev/null || \
    iptables -t nat -A PREROUTING -i tailscale0 -p tcp --dport 443 -j REDIRECT --to-port 8080

echo ""
echo "=== 5. 啟動 mitmproxy ==="
if ! command -v docker &> /dev/null; then
    echo "[ERROR] Docker 未安裝"
    exit 1
fi
docker compose up -d

echo ""
echo "=== 等待容器啟動 ==="
sleep 3
docker compose ps

TAILSCALE_IP=$(tailscale ip -4 2>/dev/null | head -n1)

echo ""
echo "============================================"
echo "mitmweb 介面：http://${TAILSCALE_IP}:8081"
echo "這台機器的 Tailscale IP：${TAILSCALE_IP}"
echo "============================================"
echo ""
echo "下一步（手機端）："
echo "1. 手機也裝 Tailscale App，登入同一個帳號"
echo "2. 等 admin console 開通這台機器的 Exit Node 權限後，"
echo "   在手機的 Tailscale App 裡選『使用這台當 Exit Node』"
echo "3. 手機瀏覽器打開 http://mitm.it 安裝信任憑證"
