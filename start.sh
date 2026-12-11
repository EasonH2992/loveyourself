#!/bin/bash
# ============================================
# mitmproxy WireGuard 模式啟動腳本
# VM IP / 密碼：讀同目錄的 .env（沒有就複製 .env.example 改一份）
# ============================================

set -e
cd "$(dirname "$0")"

if [ ! -f .env ]; then
    echo "[ERROR] 找不到 .env，請先複製 .env.example 成 .env 並填入自己的值"
    exit 1
fi
set -a
. ./.env
set +a
if [ -z "$VM_IP" ] || [ "$VM_IP" = "CHANGE_ME" ]; then
    echo "[ERROR] .env 裡的 VM_IP 還沒填，請改成這台機器在區網的真實 IP"
    exit 1
fi

# WEB_PASSWORD 不需要使用者知道或填寫，留空就自動產生一組隨機密碼寫回 .env
if [ -z "$WEB_PASSWORD" ]; then
    WEB_PASSWORD=$(openssl rand -hex 12)
    sed -i "s/^WEB_PASSWORD=.*/WEB_PASSWORD=${WEB_PASSWORD}/" .env
    export WEB_PASSWORD
fi

echo "=== 啟動 mitmproxy (WireGuard 模式) ==="

# 確保 docker compose 可用
if ! command -v docker &> /dev/null; then
    echo "[ERROR] Docker 未安裝"
    exit 1
fi

# 啟動容器 (背景執行)
docker compose up -d

echo ""
echo "=== 等待容器啟動 ==="
sleep 3

# 確認容器狀態
docker compose ps

echo ""
echo "=== 取得 WireGuard 設定 (手機用) ==="
echo "方法一：QR Code（手機直接掃）"
docker exec mitmproxy mitmproxy --mode wireguard -p 51820 &
sleep 2
# 用 mitmweb API 取得 WireGuard conf
docker exec mitmproxy cat /home/mitmproxy/.mitmproxy/wireguard-client.conf 2>/dev/null || \
    echo "[提示] 請到 mitmweb 介面取得 WireGuard QR Code"

echo ""
echo "============================================"
echo "mitmweb 介面：http://${VM_IP}:8081"
echo "WireGuard 連線 Port：51820/udp"
echo "============================================"
echo ""
echo "下一步："
echo "1. 瀏覽器開啟 http://${VM_IP}:8081"
echo "2. 點左側選單 'WireGuard' 取得 QR Code"
echo "3. 手機安裝 WireGuard App 掃 QR Code"
echo "4. 手機開啟 VPN，確認 mitmweb 出現流量"
