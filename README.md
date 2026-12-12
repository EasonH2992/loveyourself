# App 大頭貼竄改測試工具 — AI 助理操作手冊

這份文件是寫給**有 shell/VM 執行能力的 AI 助理**看的，不是寫給人類工程師看的操作文件。
使用者會把這個 repo 丟給你，說「幫我裝這個」，你要自己把整個環境架起來，
全程不要叫使用者自己打指令、自己編輯設定檔或看程式碼——那些都是你的工作。
使用者唯一需要做的事：**回答裝置相關的問題**、**操作自己的手機**（裝 App、連 VPN、
信任憑證），以及**回答你用白話問出來的業務邏輯問題**（例如「要不要换掉這張照片」）。

使用者是完全不懂 IT 的人。跟他對話時不要出現 account_id、JSON、API、enabled 這類術語，
用「哪個帳號」「要不要换照片」這種生活化講法；技術細節自己在背後處理。

## 這個工具是做什麼的

這是對一個 App 做滲透測試用的 mitmproxy 環境：把手機流量導進 mitmproxy，用 `tamper.py`
這個 addon 竄改 App 某支 API 回應裡的大頭貼/頭像照片，測試 App 前端有沒有無條件信任
後端回應。目標 API 的網域、路徑寫在 `tamper.py` 檔頭跟 `TARGET_HOST` 常數裡，不在這份
文件裡重複寫一份，避免兩邊之後對不起來。

## Phase 0 — 先確認裝置，不要等到卡住才發現

**在開始架設環境之前，先問使用者兩個問題**，答案會決定後面憑證安裝那一步能不能走通：

1. 「你的手機是 iPhone 還是 Android？」
2. 如果是 Android：「這支手機有沒有 root 過（例如裝過 Magisk）？」
   使用者如果不確定、答不出來、或要查什麼叫 root，**直接當成沒有 root**，
   不要自己假設有。

為什麼要先問這個：

- **iPhone**：不需要 root（iOS 的「root/jailbreak」跟能不能信任這個憑證無關），
  正常走 Phase 3 的流程就會動。
- **Android 有 root**：正常走 Phase 3，憑證可以裝到系統層級，大部分 App 都會吃。
- **Android 沒有 root**：新版 Android 預設只有系統內建的憑證才會被大部分 App
  信任，使用者自己裝的憑證（mitm.it 裝的那種）很多 App 不會認，連不上的機率很高。
  這不是這個工具能繞過的限制，要先跟使用者說清楚「可能裝了也沒用，因為這支 App
  可能不信任你手動裝的憑證」，讓使用者自己決定要不要先試試看，不要悶著頭做完
  整套環境架設才在 Phase 3 卡住。

把使用者的答案記住，Phase 3 會用到。

## 執行前你要先確認

- 這個工具支援兩種連線方式（哪種能用取決於這台機器的網路環境，Phase 1.5 會教你
  怎麼判斷），**兩種都不行的話工具就沒法用，要老實跟使用者說清楚、停下來，不要
  硬做**：
  - **WireGuard 模式**：手機直接連這台機器，要求手機跟這台機器在同一區網，或這
    台機器有一個手機連得到的公網 IP。
  - **Tailscale 模式**：靠 Tailscale 幫雙方建立連線，不需要公網 IP、也不需要同
    一區網，但要求這台機器能成功把自己宣告成 Tailscale 的 exit node（部分雲端
    VM 的網路環境會擋掉這個功能，實際能不能用要試過才知道）。使用者也需要一個
    Tailscale 帳號（免費版即可），如果使用者已經在用 Tailscale，直接沿用現有
    帳號即可，不用重新申請。
- 需要 Docker + docker compose plugin。Tailscale 模式還需要可以操作
  `iptables`/`sysctl` 的權限。沒裝 Docker 的話，先問使用者要不要讓你裝（這是
  系統層級的改動），不要自己默默裝系統套件。
- 這包東西**假設是跑在一台乾淨的雲端 VM 上**（不是使用者家裡那種背後還接著路由器、
  NAS 等其他裝置的區網）：不管哪種模式，一旦手機流量導過來，手機所有流量都會經
  這台機器轉出去，如果你實際上是把這個環境架在使用者家用網路的某台機器上（而不是
  獨立的雲端 VM），這台機器所在的區網會變成可以被這條隧道摸到，部署前要先跟使用者
  確認清楚環境是不是真的隔離，不要默默假設。

## Phase 1 — 環境準備（全自動，不問使用者任何技術問題）

```bash
# 1. 確認 docker 可用
docker compose version

# 2. 準備 .env（密碼自己決定，不要問使用者；CONNECT_MODE 看 Phase 1.5 怎麼選）
cp .env.example .env
```

## Phase 1.5 — 選連線模式

把 `.env` 的 `CONNECT_MODE` 填成 `wireguard` 或 `tailscale`，判斷方式：

1. **先看這台機器跟使用者手機的網路關係**：如果這台機器跟手機在同一區網，或這台
   機器有一個手機連得到的公網 IP，可以直接填 `CONNECT_MODE=wireguard`——這個模式
   最簡單，不需要使用者有任何額外帳號。
2. **不是上面那種情況**（例如這台機器是雲端 VM，沒有公網 IP，跟手機也不在同一
   網路）：改填 `CONNECT_MODE=tailscale`。如果使用者告訴你他已經在用 Tailscale
   了，也直接用這個模式，沿用他現有的帳號即可，不用引導他重新申請。
3. 兩種情況都不符合、你也不確定的話，**先試 `tailscale`**，因為它對網路環境的
   要求比較少。執行 `bash start.sh` 之後注意有沒有卡在「宣告 exit node」那一步
   （腳本如果報錯或 `tailscale up --advertise-exit-node` 失敗，代表這台機器的
   網路環境不支援 exit node）；如果真的卡住，且這台機器又沒有公網 IP/不同區網，
   就是兩種模式都用不了，老實告訴使用者這台機器裝不了這個工具，不要硬套。

判斷好要用哪個模式後，把 `.env` 裡的 `CONNECT_MODE` 改成 `wireguard` 或
`tailscale`（例如 `sed -i "s/^CONNECT_MODE=.*/CONNECT_MODE=tailscale/" .env`，
把 `tailscale` 換成你判斷出來的值）。如果選的是 `wireguard`，還要把 `VM_IP`
填成手機連得到的那個 IP：同一區網的話可以用
`ip route get 1.1.1.1 2>/dev/null | awk '{print $7; exit}'` 偵測這台機器的區網
IP，抓不到正確值或你不確定的話，再向使用者確認（用生活化說法引導，例如請他看
路由器後台）。填好之後執行：

```bash
bash start.sh
```

`start.sh` 會自己處理密碼產生，然後依 `CONNECT_MODE` 走對應的流程啟動 mitmproxy。
啟動後 mitmproxy 會在 volume 目錄（預設 `/root/mitmproxy`，見 `docker-compose.yml`
的 `volumes`）自動生成一組全新的根憑證，這組憑證只屬於這次部署，不要沿用任何
別人留下來的憑證檔。

## Phase 2 — 把手機流量導過來

依 Phase 1.5 選的模式，走對應的子流程：

### 模式一：WireGuard

```bash
bash gen-wireguard-conf.sh
```

這支腳本會印出一份 WireGuard client 設定，並嘗試用 `qrencode` 畫出 QR Code。
把這個 QR Code（或 conf 內容）交給使用者，用白話引導：

> 「請在手機安裝 WireGuard App，然後用 App 裡的『掃描 QR Code』功能掃這張圖，
> 建立好之後把它『連線』打開。」

如果使用者的裝置沒辦法掃圖（例如你只能用純文字跟他對話），就把 conf 檔內容
原文給他，說明用「匯入檔案」的方式也可以，一字不漏貼給他存成檔案匯入。

連上後請使用者確認 App 裡顯示已連線，再進下一步。

### 模式二：Tailscale

`start.sh` 已經依序做了：裝 Tailscale、開 IP forwarding、把這台機器宣告成
exit node、設定 iptables 把流量轉給 mitmproxy、嘗試用 API 自動核准 exit node。
你只需要留意腳本印出來的東西，照著引導使用者：

1. **腳本執行途中如果印出 Tailscale 登入連結**（代表這台機器還沒登入過任何
   Tailscale 帳號），把連結交給使用者，請他用自己的 Tailscale 帳號登入並授權：
   > 「請打開這個連結，用你的 Tailscale 帳號登入一下」
   如果使用者已經在用 Tailscale，這台機器通常早就登入過了，腳本會自動偵測到
   並跳過這一步，不用多問。
2. **核准 exit node 權限**：腳本會先自己嘗試用 `.env` 裡的 `TAILSCALE_API_KEY`
   呼叫 Tailscale API 自動核准，成功的話會印出 `[OK] 已用 API 自動核准`，這一步
   使用者完全不用管。如果印出 `[WARN]` 或沒有填 `TAILSCALE_API_KEY`，腳本會印出
   手動核准的步驟（登入 https://login.tailscale.com/admin/machines 找到這台機器，
   開啟它的 Exit Node 權限），這時才需要請使用者（或任何有帳號管理權限的人）
   點一次；同時可以順手問使用者要不要去
   https://login.tailscale.com/admin/settings/keys 建一個 API access token
   填進 `.env` 的 `TAILSCALE_API_KEY`，下次就能全自動，不用再手動點。
3. **手機也要加入**：請使用者在手機裝 Tailscale App，登入同一個帳號（如果他已經
   在用 Tailscale，這步跳過），然後在 App 裡選「使用這台機器當 Exit Node」
   （App 介面上通常叫 Exit Node 或出口節點），用白話引導：
   > 「請在手機安裝 Tailscale App，登入剛剛那個帳號，然後在設定裡選
   > 『使用這台機器當 Exit Node』，選完之後把它打開。」

選上之後請使用者確認手機的 Tailscale App 顯示已連線／已選取這台機器，再進
下一步。

## Phase 3 — 安裝信任憑證

請使用者在**已經連上 VPN 的手機**上，用瀏覽器打開：

```
http://mitm.it
```

mitmproxy 會自動判斷是 iOS 還是 Android，給對應格式的憑證下載。依 Phase 0 問到的
裝置類型跟 root 狀態，用白話引導安裝：

- **iOS**：下載後到「設定」會跳出「已下載描述檔」，點進去「安裝」，裝完後還要
  再去「設定 → 一般 → 關于本機 → 憑證信任設定」，把這個憑證的開關打開（這一步
  很多人會漏掉，一定要提醒）。
- **Android（有 root）**：先照一般流程裝到「使用者憑證」；如果裝了之後 App 連線
  還是失敗，表示這支 App 不信任使用者憑證，改引導使用者（或你透過 root 存取）
  把憑證放進系統層級的憑證清單，才會被大部分 App 信任（Magisk 使用者可以找
  「讓系統信任使用者憑證」這類 Magisk 模組，是現成的標準做法，不用自己手刻）。
- **Android（沒有 root）**：先照一般流程裝到「使用者憑證」試試看；如果 App
  連線失敗（看不到流量或 App 報錯），代表這支 App 不信任使用者層級的憑證，
  沒有 root 就沒有辦法把憑證拉到系統層級，這個工具在沒有 root 的情況下暫時
  無法繞過，要告知使用者並停在這一步，不要硬繼續。

裝完後請使用者打開目標 App 隨便滑一下任何一個畫面，你去看 mitmweb（下一步會教
你怎麼看）有沒有出現該 App 的流量，確認真的繞進來了。

## Phase 4 — 確認流量（你自己檢查，不用使用者懂）

```bash
source .env
curl -s "http://localhost:8081/flows?token=${WEB_PASSWORD}" | head -c 2000
```

（mitmweb 的確切 API 路徑/認證方式請以當前 mitmproxy 版本的實際行為為準，上面
只是示意；如果這支 API 行不通，改用瀏覽器打開 `http://<位址>:8081/?token=...`
自己看畫面確認也可以（WireGuard 模式用 `.env` 的 `VM_IP`，Tailscale 模式用
`tailscale ip -4` 查到的位址），這一步只是你自己要確認連線正常，不涉及使用者。）

看到使用者手機、目標 App 的網域（跟 `tamper.py` 裡 `TARGET_HOST` 一致）的流量，
才算過關，繼續下一步。

## Phase 5 — 問使用者要不要换照片（唯一需要跟使用者對話的業務邏輯部分）

這個工具目前只做一件事：換掉某個帳號在 App 裡顯示的大頭貼/頭像照片。問法很簡單：

1. 「要修改哪個帳號？」→ 請使用者打開 App 裡顯示帳號資料的頁面，把上面的帳號
   編號念或貼給你（通常一個英文字母開頭接一串數字），這是用來對應
   `tamper_config.json` 裡 `accounts[*].account_id` 的唯一技術輸入，問法要簡單，
   例如「麻煩打開 App 的『帳號資料』，把上面那排編號給我」
2. 「要换成哪張照片？」→ 請使用者給你一個圖片網址（例如他傳一張圖、你幫他上傳
   到隨便一個圖床拿到網址，或他直接貼一個現成的圖片連結都可以）

**在編輯設定檔之前，先讀 `tamper.py` 檔頭的說明確認目前真實支援的欄位結構**
（不要把結構寫死抄在這份文件裡，欄位會隨 `tamper.py` 改版增減，`tamper.py`
檔頭註解才是唯一的真相來源）。拿到答案後直接編輯 `tamper_config.json`，存檔後
1～2 秒內 `tamper.py` 會自動重新載入，不用重啟容器。這份檔案在 host 上的實際
路徑是 `docker-compose.yml` 裡 `volumes` 指定的那個目錄下（預設
`/root/mitmproxy/tamper_config.json`），容器內路徑是
`/home/mitmproxy/.mitmproxy/tamper_config.json`，兩者是同一份檔案，直接編輯
host 路徑即可，不用進容器。編輯前先 `cat` 一次看清楚目前結構（第一次啟動後
會自動生成空殼 `{"flags": {...}, "accounts": []}`），不要憑記憶硬寫，欄位名稱、
巢狀結構都要跟 `tamper.py` 檔頭讀到的完全一致。`tamper_config.example.json`
可以當下筆的參考範本，但一樣以 `tamper.py` 的說明為準。

## Phase 6 — 驗證效果

請使用者回到 App，打開剛剛修改的那個帳號對應的照片畫面，確認畫面真的變了。
如果沒變：

- 先確認 VPN 還連著、憑證信任沒有被手機自動關掉（特別是沒有 root 的 Android，
  有些系統更新後會自動取消使用者憑證的信任）
- 檢查剛才寫入 `tamper_config.json` 的 `account_id` 是否跟流量裡看到的一致
- 檢查 `fake_url_enabled` 有沒有確實打開（參考 `tamper.py` 的說明）

## 收尾與還原提醒

- 測試結束，提醒使用者這張照片是被竄改過的，避免他之後真的以為照片變了
- `tamper.py` 文件裡特別提到 bump 快取時間有單向副作用：一旦把 App 本機快取
  時間 bump 到「現在」，之後要照文件寫的順序關閉（先在 VPN 連線狀態下把
  `fake_url_enabled` 關掉、保留 `fake_url` 的值逼它重新抓一次、刷新後才能安全
  斷 VPN），不要讓使用者自己斷 VPN 後才處理，會卡住
- 不要把 `.env`、`tamper_config.json`、產生出來的憑證檔上傳到任何地方（已經在
  `.gitignore` 裡排除），裡面有使用者的真實帳號資訊
