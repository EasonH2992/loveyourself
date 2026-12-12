#!/bin/bash
# ============================================
# mitmproxy 啟動腳本，支援兩種連線模式（看 .env 的 CONNECT_MODE）：
#   wireguard  — mitmproxy 內建 WireGuard server，手機要能直接連到這台機器
#                （同一區網，或這台機器有公網 IP）
#   tailscale  — 這台機器透過 Tailscale 宣告成 exit node，手機選用後
#                全流量導過來，不需要公網 IP，但這台機器要支援 exit node
# 這支腳本假設在 VM 的「主機系統」上跑（不是 docker 容器內），
# 因為 tailscale 模式的 exit node 宣告跟 iptables 轉發規則都要在主機網路層設定。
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

if [ "$CONNECT_MODE" != "wireguard" ] && [ "$CONNECT_MODE" != "tailscale" ]; then
    echo "[ERROR] .env 裡的 CONNECT_MODE 要填 wireguard 或 tailscale（見 README Phase 1.5）"
    exit 1
fi

# WEB_PASSWORD 不需要使用者知道或填寫，留空就自動產生一組隨機密碼寫回 .env
if [ -z "$WEB_PASSWORD" ]; then
    WEB_PASSWORD=$(openssl rand -hex 12)
    sed -i "s/^WEB_PASSWORD=.*/WEB_PASSWORD=${WEB_PASSWORD}/" .env
    export WEB_PASSWORD
fi

if ! command -v docker &> /dev/null; then
    echo "[ERROR] Docker 未安裝"
    exit 1
fi

if [ "$CONNECT_MODE" = "wireguard" ]; then
    echo "=== 連線模式：WireGuard ==="
    if [ -z "$VM_IP" ] || [ "$VM_IP" = "CHANGE_ME" ]; then
        echo "[ERROR] .env 裡的 VM_IP 還沒填，請改成手機能直接連到的那個 IP"
        exit 1
    fi
    export MITM_MODE_FLAG="wireguard@0.0.0.0:51820"
    export LISTEN_HOST="$VM_IP"

    echo "=== 啟動 mitmproxy ==="
    docker compose up -d
    sleep 3
    docker compose ps

    echo ""
    echo "============================================"
    echo "mitmweb 介面：http://${VM_IP}:8081"
    echo "WireGuard 連線 Port：51820/udp"
    echo "============================================"
    echo ""
    echo "下一步：執行 bash gen-wireguard-conf.sh 取得手機要用的 WireGuard 設定"
    exit 0
fi

# CONNECT_MODE = tailscale
echo "=== 連線模式：Tailscale (exit node) ==="
export MITM_MODE_FLAG="transparent"
export LISTEN_HOST="0.0.0.0"

ALREADY_UP=""
if command -v tailscale &> /dev/null && tailscale status &> /dev/null; then
    ALREADY_UP="1"
fi

if [ -z "$ALREADY_UP" ]; then
    echo "=== 1. 安裝 Tailscale ==="
    if ! command -v tailscale &> /dev/null; then
        curl -fsSL https://tailscale.com/install.sh | sh
    fi
else
    echo "=== 1. 偵測到這台機器已經在用 Tailscale 了，跳過安裝/登入步驟 ==="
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
docker compose up -d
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
echo "1. 手機也裝 Tailscale App，登入同一個帳號（使用者已經在用的話這步跳過）"
echo "2. 等 admin console 開通這台機器的 Exit Node 權限後，"
echo "   在手機的 Tailscale App 裡選『使用這台當 Exit Node』"
echo "3. 手機瀏覽器打開 http://mitm.it 安裝信任憑證"
