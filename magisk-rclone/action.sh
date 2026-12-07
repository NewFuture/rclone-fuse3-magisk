#!/system/bin/sh

MODPATH=${MODPATH:-/data/adb/modules/rclone}

echo "Loading Environment Variables"
echo "  * 默认(Predefined): $MODPATH/env"
set -a && . "$MODPATH/env" && set +a
echo "  * 自定义(Customized): $RCLONE_CONFIG_DIR/env"

# TMPDIR 可能被外部环境污染（比如从终端 su 执行时继承了别的 App 的 TMPDIR），
# 会导致 PID 文件写到奇怪位置，出现"明明在跑却报 stale PID"。未自定义 conf/env 时固定到 /data/local/tmp。
if [ ! -f "$RCLONE_CONFIG_DIR/env" ]; then
  RCLONE_LOG_DIR=/data/local/tmp
  RCLONEWEB_PID="$RCLONE_LOG_DIR/rclone_web.pid"
  RCLONESYNC_PID="$RCLONE_LOG_DIR/rclone_sync.pid"
fi

# rclone >= v1.76: GUI 与 RC API 拆成两个端口
GUI_ADDR="${RCLONE_GUI_ADDR:-${RCLONE_RC_ADDR:-:5572}}"
API_ADDR="${RCLONE_API_ADDR:-:${RCLONE_API_PORT:-5573}}"
GUI_PORT="${GUI_ADDR##*:}"
API_PORT="${API_ADDR##*:}"

# 检查并停止正在运行的 RClone Web 进程
function check_stop_web_pid() {
  if [ -f "$RCLONEWEB_PID" ]; then
    PID=$(cat "$RCLONEWEB_PID")
    if ps -p "$PID" > /dev/null 2>&1; then
      echo "RClone Web GUI is already running with PID($PID). Stopping it..."
      kill "$PID" 2>/dev/null
      pkill -P $PID 2>/dev/null
      rm -f "$RCLONEWEB_PID"
      echo "RClone Web GUI stopped successfully."
      echo "已成功关闭 RClone Web GUI"
      return 1
    else
      echo "Found a stale PID file. Removing it..."
      rm -f "$RCLONEWEB_PID"
    fi
  fi
  return 0
}

function get_lan_ip() {
  for dev in wlan0 wlan1 ap0 swlan0 eth0; do
    ip=$(ip -4 addr show "$dev" 2>/dev/null | sed -n 's/.*inet \([0-9.]*\)\/.*/\1/p' | head -1)
    [ -n "$ip" ] && { echo "$ip"; return; }
  done
  # 兜底：默认路由源地址（可能拿到数据流量/VPN 网卡）
  ip route get 1 2>/dev/null | sed -n 's/^.*src \([0-9.]*\) .*$/\1/p'
}

function start_web() {
  LOCAL_IP=$(get_lan_ip)
  [ -z "$LOCAL_IP" ] && LOCAL_IP=127.0.0.1

  if rclone gui --help >/dev/null 2>&1; then
    # 新版 GUI 必须带 ?url=<RC API 地址>，否则前端卡在 "URL is not configured"
    URL="http://${LOCAL_IP}:${GUI_PORT}/login?url=http%3A%2F%2F${LOCAL_IP}%3A${API_PORT}"
    URL_LOCAL="http://127.0.0.1:${GUI_PORT}/login?url=http%3A%2F%2F127.0.0.1%3A${API_PORT}"
  else
    URL="http://${LOCAL_IP}:${GUI_PORT}"
    URL_LOCAL="http://127.0.0.1:${GUI_PORT}"
  fi

  echo "RClone Web GUI will start at: ${URL}"
  echo "Open the following URL in your browser to access the web GUI:"
  echo "浏览器访问: ${URL} 进行配置"
  echo "（本机访问可用: ${URL_LOCAL}）"

  nohup rclone-web > "$RCLONE_LOG_DIR/rclone-web.log" 2>&1 &
  PID=$!
  echo "$PID" > "$RCLONEWEB_PID"

  # 真启动校验：旧版只看 $! 就报成功，rclone 秒退也发现不了
  i=0
  while [ $i -lt 6 ]; do
    sleep 0.5
    i=$((i + 1))
    kill -0 "$PID" 2>/dev/null || break
  done

  if kill -0 "$PID" 2>/dev/null; then
    echo "RClone Web GUI started with PID($PID)."
    echo "网页已启动 $URL"
  else
    echo "========================================="
    echo "启动失败: rclone 进程已退出 (PID $PID)，真实日志如下："
    echo "========================================="
    tail -20 "$RCLONE_LOG_DIR/rclone-web.log" 2>/dev/null
    echo "========================================="
    rm -f "$RCLONEWEB_PID"
    return 1
  fi
}

if check_stop_web_pid; then
  start_web
fi
