#!/bin/bash
# ============================================
# 產生手機用的 WireGuard client conf（只在 CONNECT_MODE=wireguard 時使用）
# 自動把 endpoint 換成 .env 裡設定的 VM_IP
# ============================================

cd "$(dirname "$0")"
set -a
[ -f .env ] && . ./.env
set +a
if [ -z "$VM_IP" ] || [ "$VM_IP" = "CHANGE_ME" ]; then
    echo "[ERROR] .env 裡的 VM_IP 還沒填，請改成這台機器能讓手機直接連到的 IP"
    exit 1
fi
if [ -z "$WEB_PASSWORD" ]; then
    echo "[ERROR] .env 裡的 WEB_PASSWORD 是空的，請先執行 start.sh 啟動一次（會自動產生這組密碼）"
    exit 1
fi
WG_PORT="51820"

echo "=== 取得 mitmproxy WireGuard 設定 ==="

RAW_CONF=$(curl -s "http://localhost:8081/wireguard/client?token=${WEB_PASSWORD}")

if echo "$RAW_CONF" | grep -q "Endpoint"; then
    FIXED_CONF=$(echo "$RAW_CONF" | sed "s/Endpoint = .*/Endpoint = ${VM_IP}:${WG_PORT}/")
    echo ""
    echo "=== 修正後的 WireGuard Client Conf ==="
    echo "$FIXED_CONF"
    echo ""

    echo "$FIXED_CONF" > /root/mitmproxy/wg-client.conf
    echo "[OK] 已存至 /root/mitmproxy/wg-client.conf"

    if command -v qrencode &> /dev/null; then
        echo ""
        echo "=== QR Code（手機掃描）==="
        qrencode -t ansiutf8 "$FIXED_CONF"
    else
        echo ""
        echo "[提示] 安裝 qrencode 可直接顯示 QR Code："
        echo "  apt-get install -y qrencode"
        echo "  qrencode -t ansiutf8 < /root/mitmproxy/wg-client.conf"
    fi
else
    echo "[ERROR] 無法取得 WireGuard conf，API 回應："
    echo "$RAW_CONF"
    echo ""
    echo "請直接用以下指令查看 mitmweb 介面的 WireGuard 頁面："
    echo "  http://${VM_IP}:8081/?token=${WEB_PASSWORD}"
fi
