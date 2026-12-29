#!/bin/bash

# ====================================================================
# Sing-Box Multi-Protocol Installation Script (Refactored Replicated Version)
# Author: 哆啦D夢|DuolaD (https://github.com/DuolaD)
# ====================================================================
# A clean, modular, and robust replication of sing-box installation script.
# Focuses on code readability, robust JSON manipulation via jq,
# and system safety while maintaining 100% feature parity.

export LANG=en_US.UTF-8

# --- ANSI Color Schemes & Console Output Helpers ---
red='\033[0;31m'
green='\033[0;32m'
yellow='\033[0;33m'
blue='\033[0;36m'
bblue='\033[0;34m'
plain='\033[0m'

red()    { echo -e "\033[31m\033[01m$1\033[0m"; }
green()  { echo -e "\033[32m\033[01m$1\033[0m"; }
yellow() { echo -e "\033[33m\033[01m$1\033[0m"; }
blue()   { echo -e "\033[36m\033[01m$1\033[0m"; }
white()  { echo -e "\033[37m\033[01m$1\033[0m"; }
readp()  { read -e -p "$(yellow "$1")" $2; }

# --- Script Validation ---
[[ $EUID -ne 0 ]] && yellow "请以root模式运行脚本" && exit
stty erase $'\b' 2>/dev/null || stty erase '^H' 2>/dev/null

# --- Global Configuration Paths & Constants ---
SBFOLDER="/var/Sing-Box-DuolaD"
SBFILES="$SBFOLDER/sb.json"
SCRIPT_URL="https://raw.githubusercontent.com/DuolaD/Sing-Box-DuolaD/main/sb.sh"
SCRIPT_SHORTCUT="/usr/bin/sb"
SCRIPT_VERSION="DuolaD_DEV"

# --- Detect Operating System ---
detect_system() {
  if [[ -f /etc/redhat-release ]]; then
    release="Centos"
  elif cat /etc/issue | grep -q -E -i "alpine"; then
    release="alpine"
  elif cat /etc/issue | grep -q -E -i "debian"; then
    release="Debian"
  elif cat /etc/issue | grep -q -E -i "ubuntu"; then
    release="Ubuntu"
  elif cat /etc/issue | grep -q -E -i "centos|red hat|redhat"; then
    release="Centos"
  elif cat /proc/version | grep -q -E -i "debian"; then
    release="Debian"
  elif cat /proc/version | grep -q -E -i "ubuntu"; then
    release="Ubuntu"
  elif cat /proc/version | grep -q -E -i "centos|red hat|redhat"; then
    release="Centos"
  else
    red "脚本不支持当前的系统，请选择使用Ubuntu,Debian,Centos系统。" && exit
  fi
  
  vsid=$(grep -i version_id /etc/os-release | cut -d \" -f2 | cut -d . -f1)
  op=$(cat /etc/redhat-release 2>/dev/null || cat /etc/os-release 2>/dev/null | grep -i pretty_name | cut -d \" -f2)
  
  if [[ $(echo "$op" | grep -i -E "arch") ]]; then
    red "脚本不支持当前的 $op 系统，请选择使用Ubuntu,Debian,Centos系统。" && exit
  fi
  
  version=$(uname -r | cut -d "-" -f1)
  [[ -z $(systemd-detect-virt 2>/dev/null) ]] && vi=$(virt-what 2>/dev/null) || vi=$(systemd-detect-virt 2>/dev/null)
  
  case $(uname -m) in
    armv7l) cpu=armv7;;
    aarch64) cpu=arm64;;
    x86_64) cpu=amd64;;
    *) red "目前脚本不支持$(uname -m)架构" && exit;;
  esac
  
  if [[ -n $(sysctl net.ipv4.tcp_congestion_control 2>/dev/null | awk -F ' ' '{print $3}') ]]; then
    bbr=$(sysctl net.ipv4.tcp_congestion_control | awk -F ' ' '{print $3}')
  elif [[ -n $(ping 10.0.0.2 -c 2 | grep ttl) ]]; then
    bbr="Openvz版bbr-plus"
  else
    bbr="Openvz/Lxc"
  fi
  hostname=$(hostname)
}

# --- Install OS Dependencies ---
install_dependencies() {
  if [ ! -f sb_update ]; then
    green "首次安装Sing-box脚本必要的依赖……"
    if command -v apk >/dev/null 2>&1; then
      apk update
      apk add bash libc6-compat jq openssl procps busybox-extras iproute2 iputils coreutils expect git socat iptables grep tar unzip tzdata util-linux curl wget
      # 这两个包在 community 源，默认没有启用；apk 只要缺一个包就会全部不装，因此单独安装
      apk add virt-what >/dev/null 2>&1
      apk add libqrencode-tools >/dev/null 2>&1
    else
      if [[ $release = "Centos" && ${vsid} =~ 8 ]]; then
        cd /etc/yum.repos.d/ && mkdir -p backup && mv *repo backup/ 2>/dev/null
        curl -o /etc/yum.repos.d/CentOS-Base.repo http://mirrors.aliyun.com/repo/Centos-8.repo
        sed -i -e "s|mirrors.cloud.aliyuncs.com|mirrors.aliyun.com|g" /etc/yum.repos.d/CentOS-*
        sed -i -e "s|releasever|releasever-stream|g" /etc/yum.repos.d/CentOS-*
        yum clean all && yum makecache
        cd
      fi
      
      if [ -x "$(command -v apt-get)" ]; then
        apt update -y
        apt install jq cron socat busybox iptables-persistent coreutils util-linux -y
      elif [ -x "$(command -v yum)" ]; then
        yum update -y && yum install epel-release -y
        yum install jq socat busybox coreutils util-linux -y
      elif [ -x "$(command -v dnf)" ]; then
        dnf update -y
        dnf install jq socat busybox coreutils util-linux -y
      fi
      
      if [ -x "$(command -v yum)" ] || [ -x "$(command -v dnf)" ]; then
        local pm="yum"
        [ -x "$(command -v dnf)" ] && pm="dnf"
        $pm install -y cronie iptables-services
        systemctl enable iptables >/dev/null 2>&1
        systemctl start iptables >/dev/null 2>&1
      fi
      
      # 精简系统可能缺少这些命令。systemctl 包是给没有 systemd 的容器用的替代品，与 systemd 冲突，已有 systemctl 时不能安装
      if [ -x "$(command -v apt-get)" ]; then
        command -v ping >/dev/null 2>&1 || apt-get install -y iputils-ping
        command -v ip >/dev/null 2>&1 || apt-get install -y iproute2
        command -v systemctl >/dev/null 2>&1 || apt-get install -y systemctl
      fi
    fi
    
    local packages=("curl" "openssl" "iptables" "tar" "unzip" "expect" "wget" "xxd" "python3" "qrencode" "git")
    for pkg in "${packages[@]}"; do
      if ! command -v "$pkg" &> /dev/null; then
        if [ -x "$(command -v apt-get)" ]; then
          apt-get install -y "$pkg"
        elif [ -x "$(command -v yum)" ]; then
          yum install -y "$pkg"
        elif [ -x "$(command -v dnf)" ]; then
          dnf install -y "$pkg"
        fi
      fi
    done
    touch sb_update
  fi
}

# --- Network & Warp Utilities ---
get_public_ipv4() {
  local ip=""
  ip=$(curl -s4m3 https://icanhazip.com -k 2>/dev/null)
  [[ -z "$ip" || ! "$ip" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]] && ip=$(curl -s4m3 https://api.ipify.org 2>/dev/null)
  [[ -z "$ip" || ! "$ip" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]] && ip=$(curl -s4m3 https://api64.ipify.org 2>/dev/null)
  [[ -z "$ip" || ! "$ip" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]] && ip=$(curl -s4m3 https://checkip.amazonaws.com 2>/dev/null)
  echo "$ip" | tr -d '[:space:]'
}

get_public_ipv6() {
  local ip=""
  ip=$(curl -s6m3 https://icanhazip.com -k 2>/dev/null)
  [[ -z "$ip" || ! "$ip" =~ : ]] && ip=$(curl -s6m3 https://api6.ipify.org 2>/dev/null)
  [[ -z "$ip" || ! "$ip" =~ : ]] && ip=$(curl -s6m3 https://api64.ipify.org 2>/dev/null)
  [[ -z "$ip" || ! "$ip" =~ : ]] && ip=$(curl -s6m3 https://checkip.amazonaws.com 2>/dev/null)
  echo "$ip" | tr -d '[:space:]'
}

get_ip_location() {
  local target_ip="$1"
  local loc=""
  if [[ -n "$target_ip" ]]; then
    loc=$(curl -sm3 "http://ip-api.com/json/${target_ip}?lang=zh-CN" 2>/dev/null | sed -n 's/.*"country":"\([^"]*\)".*"city":"\([^"]*\)".*/\1 \2/p')
  fi
  echo "$loc"
}

check_proxy_ip_info() {
  local socks_port="$1"
  local v4="" v6="" v4_loc="" v6_loc=""
  local v4_display="" v6_display=""

  # 1. Query IPv4 via SOCKS5 (prefer remote DNS resolution via --socks5-hostname)
  v4=$(curl -sm5 --socks5-hostname "127.0.0.1:$socks_port" https://api4.ipify.org 2>/dev/null)
  [[ -z "$v4" || ! "$v4" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]] && v4=$(curl -sm5 --socks5-hostname "127.0.0.1:$socks_port" https://ipv4.icanhazip.com -k 2>/dev/null)
  [[ -z "$v4" || ! "$v4" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]] && v4=$(curl -sm5 --socks5-hostname "127.0.0.1:$socks_port" https://v4.ident.me 2>/dev/null)
  [[ -z "$v4" || ! "$v4" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]] && v4=$(curl -s4m5 --socks5 "127.0.0.1:$socks_port" https://icanhazip.com -k 2>/dev/null)
  v4=$(echo "$v4" | tr -d '[:space:]')

  if [[ -n "$v4" && "$v4" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    v4_loc=$(get_ip_location "$v4")
    v4_display="${green}${v4}${v4_loc:+ ($v4_loc)}${plain}"
  else
    v4_display="${yellow}无 / 无法连通${plain}"
  fi

  # 2. Query IPv6 via SOCKS5 (remote DNS resolution via --socks5-hostname allows IPv6 lookup even on IPv4-only host VPS)
  v6=$(curl -sm5 --socks5-hostname "127.0.0.1:$socks_port" https://api6.ipify.org 2>/dev/null)
  [[ -z "$v6" || ! "$v6" =~ : ]] && v6=$(curl -sm5 --socks5-hostname "127.0.0.1:$socks_port" https://ipv6.icanhazip.com -k 2>/dev/null)
  [[ -z "$v6" || ! "$v6" =~ : ]] && v6=$(curl -sm5 --socks5-hostname "127.0.0.1:$socks_port" https://v6.ident.me 2>/dev/null)
  [[ -z "$v6" || ! "$v6" =~ : ]] && v6=$(curl -sm5 -x socks5h://127.0.0.1:$socks_port https://api64.ipify.org 2>/dev/null)
  [[ -z "$v6" || ! "$v6" =~ : ]] && v6=$(curl -s6m5 --socks5 "127.0.0.1:$socks_port" https://icanhazip.com -k 2>/dev/null)
  v6=$(echo "$v6" | tr -d '[:space:]')

  if [[ -n "$v6" && "$v6" =~ : ]]; then
    v6_loc=$(get_ip_location "$v6")
    v6_display="${green}${v6}${v6_loc:+ ($v6_loc)}${plain}"
  else
    v6_display="${yellow}无 / 无法连通${plain}"
  fi

  echo -e "  ├── IPv4 出口: ${v4_display}"
  echo -e "  └── IPv6 出口: ${v6_display}"
}

get_server_ip() {
  local ip=$(cat "$SBFOLDER/server_ip.log" 2>/dev/null)
  if [[ -z "$ip" || "$ip" == "dual" ]]; then
    ip=$(cat "$SBFOLDER/v4.log" 2>/dev/null)
    [[ -z "$ip" ]] && ip=$(get_public_ipv4)
    [[ -z "$ip" ]] && ip=$(cat "$SBFOLDER/v6.log" 2>/dev/null)
    [[ -z "$ip" ]] && ip=$(get_public_ipv6)
  fi
  echo "$ip" | tr -d '[]'
}

format_uri_host() {
  local host="$1"
  if [[ "$host" =~ : && ! "$host" =~ ^\[.*\]$ ]]; then
    echo "[$host]"
  else
    echo "$host"
  fi
}


v4v6() {
  v4=$(get_public_ipv4)
  v4dq=""
  [[ -n "$v4" ]] && v4dq=$(get_ip_location "$v4")
  
  v6=""
  v6dq=""
  if ip addr show 2>/dev/null | grep -q "inet6 [23]"; then
    v6=$(get_public_ipv6)
    [[ -n "$v6" ]] && v6dq=$(get_ip_location "$v6")
  fi
}

warpcheck() {
  wgcfv6=$(curl -s6m5 https://www.cloudflare.com/cdn-cgi/trace -k | grep warp | cut -d= -f2)
  wgcfv4=$(curl -s4m5 https://www.cloudflare.com/cdn-cgi/trace -k | grep warp | cut -d= -f2)
}

detect_network_settings() {
  v4orv6() {
    if [ -z "$(get_public_ipv4)" ]; then
      echo
      red "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~"
      yellow "检测到 纯IPV6 VPS，添加NAT64"
      echo -e "nameserver 2a00:1098:2b::1\nnameserver 2a00:1098:2c::1" > /etc/resolv.conf
      ipv=prefer_ipv6
    else
      ipv=prefer_ipv4
    fi
    endip="engage.cloudflareclient.com"
  }
  warpcheck
  if [[ ! $wgcfv4 =~ on|plus && ! $wgcfv6 =~ on|plus ]]; then
    v4orv6
  else
    systemctl stop wg-quick@wgcf >/dev/null 2>&1
    kill -15 $(pgrep warp-go) >/dev/null 2>&1 && sleep 2
    v4orv6
    systemctl start wg-quick@wgcf >/dev/null 2>&1
    systemctl restart warp-go >/dev/null 2>&1
    systemctl enable warp-go >/dev/null 2>&1
    systemctl start warp-go >/dev/null 2>&1
  fi
}

tun_check() {
  if [[ $vi = "openvz" ]]; then
    TUN=$(cat /dev/net/tun 2>&1)
    if [[ ! $TUN =~ 'in bad state' ]] && [[ ! $TUN =~ '处于错误状态' ]] && [[ ! $TUN =~ 'Die Dateizugriffsnummer ist in schlechter Verfassung' ]]; then 
      red "检测到未开启TUN，现尝试添加TUN支持" && sleep 4
      cd /dev && mkdir net && mknod net/tun c 10 200 && chmod 0666 net/tun
      TUN=$(cat /dev/net/tun 2>&1)
      if [[ ! $TUN =~ 'in bad state' ]] && [[ ! $TUN =~ '处于错误状态' ]] && [[ ! $TUN =~ 'Die Dateizugriffsnummer ist in schlechter Verfassung' ]]; then 
        green "添加TUN支持失败，建议与VPS厂商沟通或后台设置开启" && exit
      else
        echo '#!/bin/bash' > /root/tun.sh && echo 'cd /dev && mkdir net && mknod net/tun c 10 200 && chmod 0666 net/tun' >> /root/tun.sh && chmod +x /root/tun.sh
        grep -qE "^ *@reboot root bash /root/tun.sh >/dev/null 2>&1" /etc/crontab || echo "@reboot root bash /root/tun.sh >/dev/null 2>&1" >> /etc/crontab
        green "TUN守护功能已启动"
      fi
    fi
  fi
}

close_firewall() {
  systemctl stop firewalld.service >/dev/null 2>&1
  systemctl disable firewalld.service >/dev/null 2>&1
  setenforce 0 >/dev/null 2>&1
  ufw disable >/dev/null 2>&1
  iptables -P INPUT ACCEPT >/dev/null 2>&1
  iptables -P FORWARD ACCEPT >/dev/null 2>&1
  iptables -P OUTPUT ACCEPT >/dev/null 2>&1
  iptables -t mangle -F >/dev/null 2>&1
  iptables -F >/dev/null 2>&1
  iptables -X >/dev/null 2>&1
  netfilter-persistent save >/dev/null 2>&1
  if [[ -n $(apachectl -v 2>/dev/null) ]]; then
    systemctl stop httpd.service >/dev/null 2>&1
    systemctl disable httpd.service >/dev/null 2>&1
    service apache2 stop >/dev/null 2>&1
    systemctl disable apache2 >/dev/null 2>&1
  fi
  sleep 1
  green "执行开放端口，关闭防火墙完毕"
}

openyn() {
  red "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~"
  readp "是否开放端口，关闭防火墙？\n1: 是，执行 (回车默认)\n2: 否，跳过！自行处理\n请选择【1-2】:" action
  if [[ -z $action ]] || [[ "$action" = "1" ]]; then
    close_firewall
  elif [[ "$action" = "2" ]]; then
    echo
  else
    red "输入错误,请重新选择" && openyn
  fi
}

# --- Core Sing-Box Installer ---
inssb() {
  red "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~"
  green "使用哪个内核版本？"
  yellow "1: 使用目前最新正式版内核 (回车默认)"
  yellow "2: 手动输入 Release Tag 指定版本 (例如：1.13.0 或 1.13.0-alpha.1，仅支持 1.13.0 或更高版本)"
  readp "请选择【1-2】:" menu
  if [[ -z "$menu" ]] || [[ "$menu" = "1" ]]; then
    green "正在获取最新正式版 Sing-box 内核版本..."
    sbcore=$(curl -Ls https://github.com/SagerNet/sing-box/releases/latest | grep -oP 'tag/v\K[0-9.]+' | head -n 1)
  elif [[ "$menu" = "2" ]]; then
    readp "请输入 Sing-box 版本号 Tag：" custom_tag
    sbcore="${custom_tag#v}"
    sbcore="${sbcore#V}"
  else
    red "输入错误，请重新选择" && inssb
    return
  fi

  if [[ -z "$sbcore" ]]; then
    red "未获取到有效的 Sing-box 版本号，安装失败！" && exit
  fi

  green "开始下载并安装 Sing-box 内核版本 v$sbcore ..."
  sbname="sing-box-$sbcore-linux-$cpu"
  mkdir -p "$SBFOLDER"
  curl -L -o "$SBFOLDER/sing-box.tar.gz" -# --retry 2 "https://github.com/SagerNet/sing-box/releases/download/v$sbcore/$sbname.tar.gz"
  if [[ -f "$SBFOLDER/sing-box.tar.gz" ]]; then
    tar xzf "$SBFOLDER/sing-box.tar.gz" -C "$SBFOLDER" 2>/dev/null
    if [[ -f "$SBFOLDER/$sbname/sing-box" ]]; then
      mv "$SBFOLDER/$sbname/sing-box" "$SBFOLDER/sing-box"
      rm -rf "$SBFOLDER/sing-box.tar.gz" "$SBFOLDER/$sbname"
    fi
    if [[ -f "$SBFOLDER/sing-box" ]]; then
      chown root:root "$SBFOLDER/sing-box"
      chmod +x "$SBFOLDER/sing-box"
      blue "成功安装 Sing-box 内核版本：$("$SBFOLDER/sing-box" version | awk '/version/{print $NF}')"
      sbnh=$("$SBFOLDER/sing-box" version 2>/dev/null | awk '/version/{print $NF}' 2>/dev/null | cut -d '.' -f 1,2)
    else
      rm -rf "$SBFOLDER/sing-box.tar.gz" "$SBFOLDER/$sbname"
      red "下载 Sing-box 内核不完整或该版本 Tag 不存在，安装失败，请重新运行安装并核对版本号！" && exit
    fi
  else
    red "下载 Sing-box 内核失败，请再运行安装一次，并检测 VPS 的网络是否可以访问 GitHub" && exit
  fi
}

# --- Certificate Generation & Acms.sh wrapping ---
get_self_domain() {
  cat /var/Sing-Box-DuolaD/self_domain.log 2>/dev/null || echo "dl.delivery.mp.microsoft.com"
}

get_proto_mode() {
  local tag="$1"
  local mode=$(grep "^${tag}:" /var/Sing-Box-DuolaD/proto_mode.log 2>/dev/null | cut -d: -f2 | tr -d ' \r\n')
  if [[ -z "$mode" ]]; then
    if systemctl is-active --quiet caddy 2>/dev/null || rc-service caddy status 2>/dev/null | grep -q "started" || [[ -f /usr/local/bin/caddy ]]; then
      mode="caddy"
    else
      mode="direct"
    fi
  fi
  echo "$mode"
}

set_proto_mode() {
  local tag="$1"
  local mode="$2"
  mkdir -p /var/Sing-Box-DuolaD
  touch /var/Sing-Box-DuolaD/proto_mode.log
  sed -i "/^${tag}:/d" /var/Sing-Box-DuolaD/proto_mode.log
  echo "${tag}:${mode}" >> /var/Sing-Box-DuolaD/proto_mode.log
}

# 可以经过 Caddy 443 反代的协议
CADDY_PROTO_TAGS=("vless-ws-tls-sb" "vless-hu-tls-sb" "vless-h2-tls-sb" "vmess-ws-tls-sb" "vmess-hu-tls-sb" "vmess-h2-tls-sb" "trojan-ws-tls-sb" "trojan-hu-tls-sb" "trojan-h2-tls-sb")

caddy_running() {
  systemctl is-active --quiet caddy 2>/dev/null || rc-service caddy status 2>/dev/null | grep -q "started"
}

# 从 Caddy 的输出中取出最后一条错误；旧版格式是“Error: 原因”，新版是 JSON
caddy_error() {
  local line=$(grep -E '^Error|"level":"(error|fatal)"' | tail -n 1)
  [[ "$line" == "{"* ]] && line=$(jq -r '.msg + (if .error then ": " + (.error | tostring) else "" end)' <<< "$line" 2>/dev/null)
  [[ -n "$line" ]] && echo "${line:0:500}"
}

# 检查 Caddy 配置和证书能否加载，失败时显示原因
check_caddyfile() {
  local out
  out=$(/usr/local/bin/caddy validate --config "$1" --adapter caddyfile 2>&1) && return 0
  red "Caddy 配置检查未通过，没有应用新配置："
  caddy_error <<< "$out"
  return 1
}

# 重启 Caddy 并确认真的可用：服务在运行，有反代协议时还要监听 443
# 结果记录在 caddy_ok，供 done_msg 使用
caddy_ok=true
restart_caddy() {
  local i reason
  caddy_ok=false
  check_caddyfile /etc/caddy/Caddyfile || return 1
  if command -v apk >/dev/null 2>&1; then
    rc-service caddy restart >/dev/null 2>&1
  else
    systemctl restart caddy >/dev/null 2>&1
  fi
  for i in {1..20}; do
    caddy_running || { sleep 0.5; caddy_running || break; }
    if ! grep -q "reverse_proxy" /etc/caddy/Caddyfile || ss -tlnp | grep -E ':443\b' | grep -q caddy; then
      caddy_ok=true
      return 0
    fi
    sleep 0.5
  done
  red "Caddy 启动失败，使用 443 反代的节点暂时无法连接！"
  reason=$(journalctl -u caddy -n 30 --no-pager -o cat 2>/dev/null | caddy_error)
  if [[ -n "$reason" ]]; then
    echo "$reason"
  elif ss -tlnp | grep -E ':443\b' | grep -qv caddy; then
    echo "端口 443 已被其他程序占用"
  fi
  yellow "查看详细原因：/usr/local/bin/caddy run --config /etc/caddy/Caddyfile --adapter caddyfile"
  return 1
}

# 操作完成的提示；Caddy 没有正常运行时不显示成功
done_msg() {
  if $caddy_ok; then
    blue "$1"
  else
    yellow "\n配置已保存，但 Caddy 没有运行或没有应用最新配置，使用 443 反代的节点可能无法连接。"
  fi
}

# 是否有协议需要 Caddy
has_caddy_proto() {
  local tag
  for tag in "${CADDY_PROTO_TAGS[@]}"; do
    [[ -f "$SBFOLDER/conf/${tag}.json" && "$(get_proto_mode "$tag")" == "caddy" ]] && return 0
  done
  return 1
}

# 443 端口被 Caddy 以外的程序占用
port_443_taken() {
  ! caddy_running && ss -tunlp | grep -q -E ":443\b"
}

# 删除协议的传输模式和证书绑定记录，避免重新新增时沿用
forget_proto() {
  sed -i "/^${1}:/d" /var/Sing-Box-DuolaD/proto_mode.log /var/Sing-Box-DuolaD/proto_certs.log 2>/dev/null
}

# 没有传输模式记录时，按现有配置判断：Caddy 有转发到该端口，或入站没有启用 TLS，就是反代模式
detect_proto_mode() {
  local file="$SBFOLDER/conf/${1}.json"
  local port=$(jq -r '.inbounds[0].listen_port // empty' "$file" 2>/dev/null)
  if [[ -n "$port" ]] && grep -qE "reverse_proxy /[^ ]* (https://)?127\.0\.0\.1:${port}( |$)" /etc/caddy/Caddyfile 2>/dev/null; then
    echo "caddy"
  elif [[ "$(jq -r '.inbounds[0].tls.enabled' "$file" 2>/dev/null)" == "false" ]]; then
    echo "caddy"
  else
    echo "direct"
  fi
}

# 路径只能用字母、数字和 . _ ~ - /，其他字符在 Caddyfile 或链接中有特殊含义
valid_path() {
  [[ "$1" =~ ^/[A-Za-z0-9._~/-]*$ && "$1" != *//* ]]
}

# 反代协议共用 443 端口，按路径区分，不能重复 (Caddy 匹配路径时不分大小写)
path_in_use() {
  local tag other
  [[ " ${CADDY_PROTO_TAGS[*]} " == *" $1 "* ]] || return 1
  for tag in "${CADDY_PROTO_TAGS[@]}"; do
    [[ "$tag" == "$1" ]] && continue
    other=$(jq -r '.inbounds[0].transport.path // empty' "$SBFOLDER/conf/${tag}.json" 2>/dev/null)
    [[ -n "$other" && "${other,,}" == "${2,,}" ]] && return 0
  done
  return 1
}

# 反代协议的路径重复或无法使用时换成新的随机路径；有改动时返回 0
# 参数为刚切换到反代的协议，重复时优先改它
fix_caddy_paths() {
  local tag file path seen=" " changed=1
  for tag in "${CADDY_PROTO_TAGS[@]/#${1:-none}/}" ${1:-}; do
    file="$SBFOLDER/conf/${tag}.json"
    [[ -n "$tag" && -f "$file" && "$(get_proto_mode "$tag")" == "caddy" ]] || continue
    path=$(jq -r '.inbounds[0].transport.path // empty' "$file" 2>/dev/null)
    if ! valid_path "$path" || [[ "$seen" == *" ${path,,} "* ]]; then
      path="/$(cat /proc/sys/kernel/random/uuid)"
      jq --arg p "$path" '.inbounds[0].transport.path = $p' "$file" > "$file.tmp" && cat "$file.tmp" > "$file" && changed=0
      rm -f "$file.tmp"
    fi
    seen+="${path,,} "
  done
  return $changed
}

# 修复旧版留下的问题：反代路径重复、Caddy 转发路径与入站不一致、AnyTLS 多出 uuid 导致 sing-box 无法启动
repair_proto_paths() {
  local tag file route changed=false
  file="$SBFOLDER/conf/anytls-sb.json"
  if jq -e '.inbounds[0].users[0] | has("uuid")' "$file" >/dev/null 2>&1; then
    jq 'del(.inbounds[0].users[0].uuid)' "$file" > "$file.tmp" && cat "$file.tmp" > "$file"
    rm -f "$file.tmp"
    strip_json_comments "$SBFOLDER/sb.json" >/dev/null
    # 只重新启动因此失败的 sing-box，用户主动停止的不启动
    if command -v apk >/dev/null 2>&1; then
      restart_running_singbox
    elif systemctl is-failed --quiet sing-box 2>/dev/null; then
      systemctl restart sing-box >/dev/null 2>&1
    fi
  fi

  [[ -f /usr/local/bin/caddy ]] || return 0
  if fix_caddy_paths; then
    strip_json_comments "$SBFOLDER/sb.json" >/dev/null
    restart_running_singbox
  fi
  for tag in "${CADDY_PROTO_TAGS[@]}"; do
    file="$SBFOLDER/conf/${tag}.json"
    [[ -f "$file" && "$(get_proto_mode "$tag")" == "caddy" ]] || continue
    route=$(jq -r '.inbounds[0] | "\(.transport.path) \(if (.tag | endswith("-h2-tls-sb")) then "https://" else "" end)127.0.0.1:\(.listen_port)"' "$file" 2>/dev/null)
    grep -qE "reverse_proxy ${route//./\\.}( |\$)" /etc/caddy/Caddyfile 2>/dev/null || changed=true
  done
  $changed || return 0
  write_caddyfile
  # 只重启正在运行的 Caddy
  caddy_running && restart_caddy >/dev/null
  return 0
}

# 按传输模式设置监听地址和 TLS：反代时只有本机的 Caddy 能连接，直连时对外监听并启用 TLS
# H2 反代时后端也要启用 TLS；有改动时返回 0
apply_proto_mode() {
  local file="$SBFOLDER/conf/${1}.json" listen="::" tls=true
  if [[ "$(get_proto_mode "$1")" == "caddy" ]]; then
    listen="127.0.0.1"
    [[ "$1" != *-h2-tls-sb ]] && tls=false
  fi
  [[ "$(jq -r '.inbounds[0] | "\(.listen) \(.tls.enabled)"' "$file" 2>/dev/null)" == "$listen $tls" ]] && return 1
  jq --arg listen "$listen" --argjson tls "$tls" '.inbounds[0] |= (.listen = $listen | .tls.enabled = $tls)' "$file" > "$file.tmp" && cat "$file.tmp" > "$file"
  local rc=$?
  rm -f "$file.tmp"
  return $rc
}

# 补上缺少的传输模式记录，并修正与模式不符的监听地址和 TLS 开关 (旧版反代时也对外监听，新增或删除协议时会改掉 TLS)
repair_proto_modes() {
  local tag file mode changed=false
  [[ -f "$SBFOLDER/sb.json" ]] || return 0
  for tag in "${CADDY_PROTO_TAGS[@]}"; do
    file="$SBFOLDER/conf/${tag}.json"
    if [[ ! -f "$file" ]]; then
      forget_proto "$tag"
      continue
    fi
    mode=$(grep "^${tag}:" /var/Sing-Box-DuolaD/proto_mode.log 2>/dev/null | cut -d: -f2 | tr -d ' \r\n')
    if [[ -z "$mode" ]]; then
      mode=$(detect_proto_mode "$tag")
      set_proto_mode "$tag" "$mode"
    fi
    # 没有安装 Caddy 时只能直连
    if [[ "$mode" == "caddy" && ! -f /usr/local/bin/caddy ]]; then
      mode="direct"
      set_proto_mode "$tag" "$mode"
    fi
    apply_proto_mode "$tag" && changed=true
  done
  $changed || return 0
  strip_json_comments "$SBFOLDER/sb.json" >/dev/null
  restart_running_singbox
}

# 只重启正在运行的 sing-box
restart_running_singbox() {
  if command -v apk >/dev/null 2>&1; then
    rc-service sing-box status 2>/dev/null | grep -q "started" && rc-service sing-box restart >/dev/null 2>&1
  else
    systemctl is-active --quiet sing-box 2>/dev/null && systemctl restart sing-box >/dev/null 2>&1
  fi
  return 0
}

# --- Reality 密钥交换方式与客户端指纹 ---
# 按协议保存 (vl_re / vl_h2_re)；没有记录的旧安装视为 x25519，保持原有的节点配置
get_reality_kex() {
  local kex=$(cat "$SBFOLDER/reality_kex_${1:-vl_re}.txt" 2>/dev/null | tr -d ' \n\r')
  [[ "$kex" == "x25519mlkem768" ]] || kex="x25519"
  echo "$kex"
}

reality_kex_name() {
  [[ "$1" == "x25519mlkem768" ]] && echo "X25519MLKEM768 (抗量子)" || echo "X25519 (传统)"
}

# Edge 指纹不带 X25519MLKEM768，只用于 x25519
reality_fp_pool() {
  if [[ "$(get_reality_kex "$1")" == "x25519mlkem768" ]]; then
    echo "firefox safari"
  else
    echo "firefox edge safari"
  fi
}

# 为指定协议随机选择指纹，并避开另一个 Reality 协议正在使用的指纹
roll_reality_fp() {
  local tag="${1:-vl_re}" other="vl_h2_re" fp
  [[ "$tag" == "vl_h2_re" ]] && other="vl_re"
  local other_fp=$(cat "$SBFOLDER/reality_fp_${other}.txt" 2>/dev/null | tr -d ' \n\r')
  local pool=()
  for fp in $(reality_fp_pool "$tag"); do
    [[ "$fp" != "$other_fp" ]] && pool+=("$fp")
  done
  echo "${pool[$((RANDOM % ${#pool[@]}))]}" > "$SBFOLDER/reality_fp_${tag}.txt"
}

init_reality_fps() {
  rm -f "$SBFOLDER/reality_fp_vl_re.txt" "$SBFOLDER/reality_fp_vl_h2_re.txt"
  roll_reality_fp "vl_re"
  roll_reality_fp "vl_h2_re"
}

get_reality_fp() {
  local tag="${1:-vl_re}"
  local file="$SBFOLDER/reality_fp_${tag}.txt"
  local fp=$(cat "$file" 2>/dev/null | tr -d ' \n\r')
  if [[ -z "$fp" || " $(reality_fp_pool "$tag") " != *" $fp "* ]]; then
    roll_reality_fp "$tag"
    fp=$(cat "$file" 2>/dev/null | tr -d ' \n\r')
  fi
  echo "$fp"
}

set_reality_kex() {
  echo "$2" > "$SBFOLDER/reality_kex_$1.txt"
  roll_reality_fp "$1"
}

# 结果写入 reality_kex；$1 为协议名称
select_reality_kex() {
  local kex_choice
  echo
  green "请选择 $1 的密钥交换方式："
  yellow "1：X25519MLKEM768 (抗量子，回车默认)"
  echo "   优点：可防止流量被录下后，将来遭量子计算机破解；握手更接近新版浏览器"
  echo "   缺点：握手包较大，少数网络或中转可能连不上；需要较新的客户端，伪装网站也要支持，否则会自动改用 X25519"
  yellow "2：X25519 (传统)"
  echo "   优点：握手包较小，兼容旧客户端和对大握手包敏感的网络"
  echo "   缺点：不能抵御将来的量子计算机破解；新版 Xray 服务端已不接受这种方式"
  while true; do
    readp "请选择【1-2】:" kex_choice
    case "$kex_choice" in
      ""|1) reality_kex="x25519mlkem768"; break ;;
      2) reality_kex="x25519"; break ;;
      *) red "输入错误，请重新选择" ;;
    esac
  done
  blue "已选择密钥交换方式：$(reality_kex_name "$reality_kex")"
}

generate_self_signed_cert() {
  local target_key="$1"
  local target_cert="$2"
  local domain="$3"
  if [[ -z "$domain" ]]; then
    domain=$(get_self_domain)
  fi
  mkdir -p /var/Sing-Box-DuolaD
  echo "$domain" > /var/Sing-Box-DuolaD/self_domain.log
  
  if ! command -v openssl &>/dev/null; then
    if command -v apt &>/dev/null; then
      apt update -y && apt install -y openssl
    elif command -v yum &>/dev/null; then
      yum install -y openssl
    fi
  fi
  
  cat > /tmp/openssl_ca.cnf <<EOF
[req]
distinguished_name = req_distinguished_name
x509_extensions = v3_ca
prompt = no

[req_distinguished_name]
CN = $domain

[v3_ca]
subjectKeyIdentifier = hash
authorityKeyIdentifier = keyid:always,issuer
basicConstraints = critical, CA:true
keyUsage = critical, digitalSignature, cRLSign, keyCertSign
extendedKeyUsage = serverAuth
subjectAltName = DNS:$domain
EOF

  openssl ecparam -genkey -name prime256v1 -out "$target_key" >/dev/null 2>&1
  openssl req -new -x509 -days 36500 -key "$target_key" -out "$target_cert" -config /tmp/openssl_ca.cnf >/dev/null 2>&1
  rm -f /tmp/openssl_ca.cnf
}

inscertificate() {
  local cur_self_dom=$(get_self_domain)
  echo
  green "请选择 SSL 证书类型:"
  yellow "1: 自签证书 ($cur_self_dom) (回车默认)"
  yellow "2: 纯 IP 证书 (由 Let's Encrypt 签发，需确保 VPS 80 端口开放且未被防火墙阻断)"
  yellow "3: 域名证书 (自动 ACME 申请，自备已解析的域名)"
  readp "请选择【1-3】:" cert_menu
  case "$cert_menu" in
    2)
      cert_type="ip"
      select_ip_cert_mode
      ;;
    3)
      cert_type="domain"
      while true; do
        readp "请输入解析至当前 VPS 的域名：" ym_domain
        if [[ -z "$ym_domain" ]]; then
          red "域名不能为空，请重新输入！"
        else
          local resolved_ip=$(dig +short "$ym_domain" 2>/dev/null || nslookup "$ym_domain" 2>/dev/null | awk '/Address:/ {print $2}' | tail -n 1)
          if [[ -z "$resolved_ip" ]]; then
            resolved_ip=$(ping -c 1 -W 2 "$ym_domain" 2>/dev/null | head -n 1 | grep -oE '[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+')
          fi
          local server_ip=$(get_server_ip)
          if [[ -z "$resolved_ip" || "$resolved_ip" != "$server_ip" ]]; then
            red "检测到域名 $ym_domain 未解析到当前 VPS 外部 IP $server_ip (解析到的 IP 是: ${resolved_ip:-无})。"
            yellow "请先确保域名解析生效，或者输入 y 忽略并强制继续："
            readp "忽略并继续？[Y/N]:" force_dns
            if [[ "$force_dns" =~ ^[Yy]$ ]]; then
              break
            fi
          else
            blue "域名解析检测通过！"
            break
          fi
        fi
      done
      mkdir -p /var/Sing-Box-DuolaD
      echo "$ym_domain" > /var/Sing-Box-DuolaD/domain.log
      ;;
    *)
      cert_type="self"
      readp "请输入自签证书伪装域名 (回车默认使用 $cur_self_dom)：" custom_self_dom
      local self_dom=${custom_self_dom:-$cur_self_dom}
      mkdir -p /var/Sing-Box-DuolaD
      echo "$self_dom" > /var/Sing-Box-DuolaD/self_domain.log
      ;;
  esac

  setup_caddy_cert
}

# --- Ports & Configuration helpers ---
chooseport() {
  if [[ -z $port ]]; then
    port=$(shuf -i 10000-65535 -n 1)
    until [[ -z $(ss -tunlp | grep -w udp | awk '{print $5}' | sed 's/.*://g' | grep -w "$port") && -z $(ss -tunlp | grep -w tcp | awk '{print $5}' | sed 's/.*://g' | grep -w "$port") ]] 
    do
      [[ -n $(ss -tunlp | grep -w udp | awk '{print $5}' | sed 's/.*://g' | grep -w "$port") || -n $(ss -tunlp | grep -w tcp | awk '{print $5}' | sed 's/.*://g' | grep -w "$port") ]] && yellow "\n端口被占用，请重新输入端口" && readp "自定义端口:" port
    done
  else
    until [[ -z $(ss -tunlp | grep -w udp | awk '{print $5}' | sed 's/.*://g' | grep -w "$port") && -z $(ss -tunlp | grep -w tcp | awk '{print $5}' | sed 's/.*://g' | grep -w "$port") ]]
    do
      [[ -n $(ss -tunlp | grep -w udp | awk '{print $5}' | sed 's/.*://g' | grep -w "$port") || -n $(ss -tunlp | grep -w tcp | awk '{print $5}' | sed 's/.*://g' | grep -w "$port") ]] && yellow "\n端口被占用，请重新输入端口" && readp "自定义端口:" port
    done
  fi
  blue "确认的端口：$port" && sleep 2
}

vlport() {
  readp "\n设置 VLESS-Reality 端口 (回车跳过为 10000-65535 之间的随机端口):" port
  chooseport
  port_vl_re=$port
}
vmport() {
  readp "\n设置 VMess-WS 端口 (回车跳过为 10000-65535 之间的随机端口):" port
  chooseport
  port_vm_ws=$port
}
hy2port() {
  readp "\n设置 Hysteria2 主端口 (回车跳过为 10000-65535 之间的随机端口):" port
  chooseport
  port_hy2=$port
}
tu5port() {
  readp "\n设置 TUIC 主端口 (回车跳过为 10000-65535 之间的随机端口):" port
  chooseport
  port_tu=$port
}
anport() {
  readp "\n设置 AnyTLS 主端口，最新内核时可用 (回车跳过为 10000-65535 之间的随机端口):" port
  chooseport
  port_an=$port
}

get_random_free_port() {
  local free_port
  while true; do
    free_port=$(shuf -i 10000-65535 -n 1)
    if [[ -z $(ss -tunlp | grep -w tcp | awk '{print $5}' | sed 's/.*://g' | grep -w "$free_port") ]] && \
       [[ -z $(ss -tunlp | grep -w udp | awk '{print $5}' | sed 's/.*://g' | grep -w "$free_port") ]]; then
      echo "$free_port"
      break
    fi
  done
}

insport() {
  red "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~"
  green "3. 设置各协议端口"
  yellow "1：自动生成选定协议的随机端口 (10000-65535范围内)，回车默认。请确保VPS后台已开放所有端口"
  yellow "2：自定义选定协议端口。请确保VPS后台已开放指定的端口"
  readp "请输入【1-2】:" port_choice
  
  local allocated_ports=()

  is_port_in_use() {
    local p="$1"
    if [[ -n $(ss -tunlp | grep -w tcp | awk '{print $5}' | sed 's/.*://g' | grep -w "$p") ]] || \
       [[ -n $(ss -tunlp | grep -w udp | awk '{print $5}' | sed 's/.*://g' | grep -w "$p") ]]; then
      return 0
    fi
    local check
    for check in "${allocated_ports[@]}"; do
      if [[ "$check" == "$p" ]]; then
        return 0
      fi
    done
    return 1
  }

  get_random_free_port() {
    local free_port
    while true; do
      free_port=$(shuf -i 10000-65535 -n 1)
      if ! is_port_in_use "$free_port"; then
        allocated_ports+=("$free_port")
        echo "$free_port"
        break
      fi
    done
  }
  
  get_cdn_port() {
    local is_tls="$1"
    local ports
    if [[ "$is_tls" == "true" ]]; then
      ports=("2053" "2083" "2087" "2096" "8443")
    else
      ports=("8080" "8880" "2052" "2082" "2086" "2095")
    fi
    local p
    local shuffled_ports=($(shuf -e "${ports[@]}"))
    for p in "${shuffled_ports[@]}"; do
      if ! is_port_in_use "$p"; then
        allocated_ports+=("$p")
        echo "$p"
        return 0
      fi
    done
    get_random_free_port
  }

  custom_port_prompt() {
    local name="$1"
    local var_name="$2"
    while true; do
      readp "\n设置 ${name} 端口 (回车跳过为 10000-65535 之间的随机端口):" port
      if [[ -z "$port" ]]; then
        port=$(get_random_free_port)
        break
      else
        chooseport
        local dup=false
        for check in "${allocated_ports[@]}"; do
          if [[ "$check" == "$port" ]]; then
            dup=true
            break
          fi
        done
        if $dup; then
          red "该端口已分配给本次安装的其他协议，请重新输入！"
        else
          allocated_ports+=("$port")
          break
        fi
      fi
    done
    eval "${var_name}=\$port"
  }

  if [ -z "$port_choice" ] || [ "$port_choice" = "1" ] ; then
    [[ "$use_vl_re" = "true" ]] && port_vl_re=$(get_random_free_port)
    [[ "$use_vl_ws_tls" = "true" ]] && port_vl_ws_tls=$(get_random_free_port)
    [[ "$use_vl_hu_tls" = "true" ]] && port_vl_hu_tls=$(get_random_free_port)
    [[ "$use_vm_ws" = "true" ]] && port_vm_ws=$(get_cdn_port "false")
    [[ "$use_vm_ws_tls" = "true" ]] && port_vm_ws_tls=$(get_cdn_port "true")
    [[ "$use_vm_hu_tls" = "true" ]] && port_vm_hu_tls=$(get_random_free_port)
    [[ "$use_tr_tls" = "true" ]] && port_tr_tls=$(get_random_free_port)
    [[ "$use_tr_ws_tls" = "true" ]] && port_tr_ws_tls=$(get_random_free_port)
    [[ "$use_tr_hu_tls" = "true" ]] && port_tr_hu_tls=$(get_random_free_port)
    [[ "$use_ss" = "true" ]] && port_ss=$(get_random_free_port)
    [[ "$use_hy2" = "true" ]] && port_hy2=$(get_random_free_port)
    [[ "$use_tu" = "true" ]] && port_tu=$(get_random_free_port)
    [[ "$use_an" = "true" ]] && port_an=$(get_random_free_port)
    [[ "$use_vm_tcp" = "true" ]] && port_vm_tcp=$(get_random_free_port)
    [[ "$use_vm_http" = "true" ]] && port_vm_http=$(get_random_free_port)
    [[ "$use_vm_quic" = "true" ]] && port_vm_quic=$(get_random_free_port)
    [[ "$use_vm_h2_tls" = "true" ]] && port_vm_h2_tls=$(get_random_free_port)
    [[ "$use_vl_h2_tls" = "true" ]] && port_vl_h2_tls=$(get_random_free_port)
    [[ "$use_tr_h2_tls" = "true" ]] && port_tr_h2_tls=$(get_random_free_port)
    [[ "$use_vl_h2_re" = "true" ]] && port_vl_h2_re=$(get_random_free_port)
    [[ "$use_socks" = "true" ]] && port_socks=$(get_random_free_port)
  else
    [[ "$use_vl_re" = "true" ]] && custom_port_prompt "VLESS-Reality" "port_vl_re"
    [[ "$use_vl_ws_tls" = "true" ]] && custom_port_prompt "VLESS-WS-TLS" "port_vl_ws_tls"
    [[ "$use_vl_hu_tls" = "true" ]] && custom_port_prompt "VLESS-HTTPUpgrade-TLS" "port_vl_hu_tls"
    [[ "$use_vm_ws" = "true" ]] && custom_port_prompt "VMess-WS" "port_vm_ws"
    [[ "$use_vm_ws_tls" = "true" ]] && custom_port_prompt "VMess-WS-TLS" "port_vm_ws_tls"
    [[ "$use_vm_hu_tls" = "true" ]] && custom_port_prompt "VMess-HTTPUpgrade-TLS" "port_vm_hu_tls"
    [[ "$use_tr_tls" = "true" ]] && custom_port_prompt "Trojan-TLS" "port_tr_tls"
    [[ "$use_tr_ws_tls" = "true" ]] && custom_port_prompt "Trojan-WS-TLS" "port_tr_ws_tls"
    [[ "$use_tr_hu_tls" = "true" ]] && custom_port_prompt "Trojan-HTTPUpgrade-TLS" "port_tr_hu_tls"
    [[ "$use_ss" = "true" ]] && custom_port_prompt "Shadowsocks" "port_ss"
    [[ "$use_hy2" = "true" ]] && custom_port_prompt "Hysteria 2" "port_hy2"
    [[ "$use_tu" = "true" ]] && custom_port_prompt "Tuic-v5" "port_tu"
    [[ "$use_an" = "true" ]] && custom_port_prompt "AnyTLS" "port_an"
    [[ "$use_vm_tcp" = "true" ]] && custom_port_prompt "VMess-TCP" "port_vm_tcp"
    [[ "$use_vm_http" = "true" ]] && custom_port_prompt "VMess-HTTP" "port_vm_http"
    [[ "$use_vm_quic" = "true" ]] && custom_port_prompt "VMess-QUIC" "port_vm_quic"
    [[ "$use_vm_h2_tls" = "true" ]] && custom_port_prompt "VMess-H2-TLS" "port_vm_h2_tls"
    [[ "$use_vl_h2_tls" = "true" ]] && custom_port_prompt "VLESS-H2-TLS" "port_vl_h2_tls"
    [[ "$use_tr_h2_tls" = "true" ]] && custom_port_prompt "Trojan-H2-TLS" "port_tr_h2_tls"
    [[ "$use_vl_h2_re" = "true" ]] && custom_port_prompt "VLESS-HTTP2-REALITY" "port_vl_h2_re"
    [[ "$use_socks" = "true" ]] && custom_port_prompt "Socks" "port_socks"
  fi
  
  echo
  blue "各协议端口确认如下"
  [[ "$use_vl_re" = "true" ]] && blue "Vless-Reality端口：$port_vl_re"
  [[ "$use_vl_ws_tls" = "true" ]] && blue "Vless-WS-TLS端口：$port_vl_ws_tls"
  [[ "$use_vl_hu_tls" = "true" ]] && blue "Vless-HTTPUpgrade-TLS端口：$port_vl_hu_tls"
  [[ "$use_vm_ws" = "true" ]] && blue "VMess-WS端口：$port_vm_ws"
  [[ "$use_vm_ws_tls" = "true" ]] && blue "VMess-WS-TLS端口：$port_vm_ws_tls"
  [[ "$use_vm_hu_tls" = "true" ]] && blue "VMess-HTTPUpgrade-TLS端口：$port_vm_hu_tls"
  [[ "$use_tr_tls" = "true" ]] && blue "Trojan-TLS端口：$port_tr_tls"
  [[ "$use_tr_ws_tls" = "true" ]] && blue "Trojan-WS-TLS端口：$port_tr_ws_tls"
  [[ "$use_tr_hu_tls" = "true" ]] && blue "Trojan-HTTPUpgrade-TLS端口：$port_tr_hu_tls"
  [[ "$use_ss" = "true" ]] && blue "Shadowsocks端口：$port_ss"
  [[ "$use_hy2" = "true" ]] && blue "Hysteria-2端口：$port_hy2"
  [[ "$use_tu" = "true" ]] && blue "Tuic-v5端口：$port_tu"
  [[ "$use_an" = "true" ]] && blue "Anytls端口：$port_an"
  [[ "$use_vm_tcp" = "true" ]] && blue "VMess-TCP端口：$port_vm_tcp"
  [[ "$use_vm_http" = "true" ]] && blue "VMess-HTTP端口：$port_vm_http"
  [[ "$use_vm_quic" = "true" ]] && blue "VMess-QUIC端口：$port_vm_quic"
  [[ "$use_vm_h2_tls" = "true" ]] && blue "VMess-H2-TLS端口：$port_vm_h2_tls"
  [[ "$use_vl_h2_tls" = "true" ]] && blue "VLESS-H2-TLS端口：$port_vl_h2_tls"
  [[ "$use_tr_h2_tls" = "true" ]] && blue "Trojan-H2-TLS端口：$port_tr_h2_tls"
  [[ "$use_vl_h2_re" = "true" ]] && blue "VLESS-HTTP2-REALITY端口：$port_vl_h2_re"
  [[ "$use_socks" = "true" ]] && blue "Socks端口：$port_socks"
  
  red "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~"
  green "4. 自动生成各个协议独立的 UUID (密码)"
  uuid_vl_re=$("$SBFOLDER/sing-box" generate uuid)
  uuid_vl_ws=$("$SBFOLDER/sing-box" generate uuid)
  uuid_vl_hu=$("$SBFOLDER/sing-box" generate uuid)
  uuid_vm_ws=$("$SBFOLDER/sing-box" generate uuid)
  uuid_vm_ws_tls=$("$SBFOLDER/sing-box" generate uuid)
  uuid_vm_hu_tls=$("$SBFOLDER/sing-box" generate uuid)
  uuid_tr_tls=$("$SBFOLDER/sing-box" generate uuid)
  uuid_tr_ws_tls=$("$SBFOLDER/sing-box" generate uuid)
  uuid_tr_hu_tls=$("$SBFOLDER/sing-box" generate uuid)
  uuid_hy2=$("$SBFOLDER/sing-box" generate uuid)
  uuid_tu=$("$SBFOLDER/sing-box" generate uuid)
  uuid_an=$("$SBFOLDER/sing-box" generate uuid)
  uuid_vm_tcp=$("$SBFOLDER/sing-box" generate uuid)
  uuid_vm_http=$("$SBFOLDER/sing-box" generate uuid)
  uuid_vm_quic=$("$SBFOLDER/sing-box" generate uuid)
  uuid_vm_h2_tls=$("$SBFOLDER/sing-box" generate uuid)
  uuid_vl_h2=$("$SBFOLDER/sing-box" generate uuid)
  uuid_tr_h2_tls=$("$SBFOLDER/sing-box" generate uuid)
  uuid_vl_h2_re=$("$SBFOLDER/sing-box" generate uuid)
  socks_username=$("$SBFOLDER/sing-box" generate uuid)
  socks_password=$("$SBFOLDER/sing-box" generate uuid)
  blue "已确认各个协议独立的 UUID (密码)已自动生成"
  
  if [[ "$use_ss" = "true" ]]; then
    blue "已确认Shadowsocks加密方式：${ss_method}"
    blue "已确认Shadowsocks密码/密钥：${ss_password}"
  fi
}

# --- JSON Config Generator (Server Side) ---
inssbjsonser() {
  # 每个协议按自己的传输模式决定是否启用 TLS：直连需要，反代时由 Caddy 处理
  local tag var mode
  for tag in "${CADDY_PROTO_TAGS[@]}"; do
    var="use_$(sed 's/^vless/vl/; s/^vmess/vm/; s/^trojan/tr/; s/-sb$//; s/-/_/g' <<< "$tag")"
    if [[ "${!var}" != "true" ]]; then
      forget_proto "$tag"
      continue
    fi
    # 全新安装时不沿用残留的记录
    [[ -f "$SBFOLDER/sb.json" ]] && grep -q "^${tag}:" /var/Sing-Box-DuolaD/proto_mode.log 2>/dev/null && continue
    mode="direct"
    if [[ -f "$SBFOLDER/conf/${tag}.json" ]]; then
      mode=$(detect_proto_mode "$tag")
    elif [[ "$use_caddy" == "true" ]]; then
      mode="caddy"
    fi
    set_proto_mode "$tag" "$mode"
  done
  proto_tls() { [[ "$(get_proto_mode "$1")" == "direct" ]] && echo "true" || echo "false"; }

  # Attempt to read existing WireGuard values from sb.json
  if [[ -f "$SBFOLDER/sb.json" ]]; then
    local clean_js=$(strip_json_comments "$SBFOLDER/sb.json")
    local cur_pvk=$(echo "$clean_js" | jq -r ' ((.outbounds[] | select(.type == "wireguard") | .private_key) // (.endpoints[] | select(.type == "wireguard") | .private_key) // empty)' 2>/dev/null | head -n 1)
    [[ -n "$cur_pvk" ]] && pvk="$cur_pvk"
    local cur_v6=$(echo "$clean_js" | jq -r ' ((.outbounds[] | select(.type == "wireguard") | .local_address[1]) // (.endpoints[] | select(.type == "wireguard") | .address[1]) // empty)' 2>/dev/null | cut -d/ -f1 | head -n 1)
    [[ -n "$cur_v6" ]] && v6="$cur_v6"
    local cur_res=$(echo "$clean_js" | jq -c ' ((.outbounds[] | select(.type == "wireguard") | .reserved) // (.endpoints[] | select(.type == "wireguard") | .peers[0].reserved) // empty)' 2>/dev/null | head -n 1)
    [[ -n "$cur_res" ]] && res="$cur_res"
    local cur_endip=$(echo "$clean_js" | jq -r ' ((.outbounds[] | select(.type == "wireguard") | .server) // (.endpoints[] | select(.type == "wireguard") | .peers[0].address) // empty)' 2>/dev/null | head -n 1)
    [[ -n "$cur_endip" ]] && endip="$cur_endip"
  fi
  : ${pvk:="g9I2sgUH6OCbIBTehkEfVEnuvInHYZvPOFhWchMLSc4="}
  : ${v6:="2606:4700:110:860e:738f:b37:f15:d38d"}
  : ${res:="[33,217,129]"}
  : ${endip:="engage.cloudflareclient.com"}
  : ${ipv:="prefer_ipv4"}

  # Attempt to load existing TLS certificate paths and Reality keys
  if [[ -f "$SBFOLDER/sb.json" ]]; then
    local clean_js=$(strip_json_comments "$SBFOLDER/sb.json")
    local cur_cert=$(echo "$clean_js" | jq -r ' (.inbounds[] | select(.tls.certificate_path != null) | .tls.certificate_path) // empty' 2>/dev/null | head -n 1)
    [[ -n "$cur_cert" ]] && certificatec="$cur_cert"
    local cur_key=$(echo "$clean_js" | jq -r ' (.inbounds[] | select(.tls.key_path != null) | .tls.key_path) // empty' 2>/dev/null | head -n 1)
    [[ -n "$cur_key" ]] && certificatep="$cur_key"
    local cur_ym=$(echo "$clean_js" | jq -r ' (.inbounds[] | select(.tls.server_name != null and .tls.reality == null) | .tls.server_name) // empty' 2>/dev/null | head -n 1)
    [[ -n "$cur_ym" ]] && ym_domain="$cur_ym"
    local cur_vl_ym=$(echo "$clean_js" | jq -r ' (.inbounds[] | select(.tls.reality != null) | .tls.server_name) // empty' 2>/dev/null | head -n 1)
    [[ -n "$cur_vl_ym" ]] && ym_vl_re="$cur_vl_ym"
    
    local cur_priv=$(echo "$clean_js" | jq -r ' (.inbounds[] | select(.tls.reality != null) | .tls.reality.private_key) // empty' 2>/dev/null | head -n 1)
    [[ -n "$cur_priv" ]] && private_key="$cur_priv"
    local cur_pub=$(cat "$SBFOLDER/public.key" 2>/dev/null)
    [[ -n "$cur_pub" ]] && public_key="$cur_pub"
    local cur_sid=$(echo "$clean_js" | jq -r ' (.inbounds[] | select(.tls.reality != null) | .tls.reality.short_id[0]) // empty' 2>/dev/null | head -n 1)
    [[ -n "$cur_sid" ]] && short_id="$cur_sid"
  fi

  # Reality key fallbacks if empty (private.key 是 TLS 证书私钥，不可混用)
  if [[ -z "$private_key" && -f "$SBFOLDER/reality_private.key" ]]; then
    private_key=$(cat "$SBFOLDER/reality_private.key" 2>/dev/null)
  fi
  if [[ -z "$public_key" && -f "$SBFOLDER/public.key" ]]; then
    public_key=$(cat "$SBFOLDER/public.key" 2>/dev/null)
  fi

  # TLS certificate fallbacks if empty
  if [[ -z "$certificatec" ]]; then
    local cert_type=$(cat /var/Sing-Box-DuolaD/cert_type.log 2>/dev/null)
    if [[ "$cert_type" == "ip" && -f "/var/Sing-Box-DuolaD/ip_cert.pem" ]]; then
      certificatec="/var/Sing-Box-DuolaD/ip_cert.pem"
      certificatep="/var/Sing-Box-DuolaD/ip_private.key"
      ym_domain=""
    elif [[ -f "/var/Sing-Box-DuolaD/domain.log" && -f "/var/Sing-Box-DuolaD/domain_cert.pem" ]]; then
      certificatec="/var/Sing-Box-DuolaD/domain_cert.pem"
      certificatep="/var/Sing-Box-DuolaD/domain_private.key"
      ym_domain=$(cat /var/Sing-Box-DuolaD/domain.log 2>/dev/null)
      ym_domain="${ym_domain#\*.}"
    elif [[ -f "$SBFOLDER/cert.pem" ]]; then
      certificatec="$SBFOLDER/cert.pem"
      certificatep="$SBFOLDER/private.key"
      ym_domain=$(get_self_domain)
    else
      certificatec="/var/Sing-Box-DuolaD/cert.pem"
      certificatep="/var/Sing-Box-DuolaD/private.key"
      ym_domain=$(get_self_domain)
    fi
  fi

  : ${ym_domain:=$(get_self_domain)}
  : ${ym_vl_re:="www.samsung.com"}
  : ${certificatec:="/var/Sing-Box-DuolaD/cert.pem"}
  : ${certificatep:="/var/Sing-Box-DuolaD/private.key"}

  # VLESS-Reality
  local vl_re_inb='{
    "type": "vless",
    "tag": "vless-reality-sb",
    "listen": "::",
    "listen_port": '"${port_vl_re:-443}"',
    "users": [
      {
        "uuid": "'"${uuid_vl_re}"'",
        "flow": "xtls-rprx-vision"
      }
    ],
    "tls": {
      "enabled": true,
      "server_name": "'"${ym_vl_re:-www.samsung.com}"'",
      "reality": {
        "enabled": true,
        "handshake": {
          "server": "'"${ym_vl_re:-www.samsung.com}"'",
          "server_port": 443
        },
        "private_key": "'"${private_key}"'",
        "short_id": ["'"${short_id}"'"]
      }
    }
  }'

  # VLESS-WS-TLS
  local vl_ws_tls_inb='{
    "type": "vless",
    "tag": "vless-ws-tls-sb",
    "listen": "::",
    "listen_port": '"${port_vl_ws_tls:-443}"',
    "users": [
      {
        "uuid": "'"${uuid_vl_ws}"'"
      }
    ],
    "transport": {
      "type": "ws",
      "path": "/'"${uuid_vl_ws}"'",
      "max_early_data": 2048,
      "early_data_header_name": "Sec-WebSocket-Protocol"
    },
    "tls": {
      "enabled": '"$(proto_tls vless-ws-tls-sb)"',
      "server_name": "'"${ym_domain}"'",
      "certificate_path": "'"${certificatec}"'",
      "key_path": "'"${certificatep}"'"
    }
  }'

  # VLESS-HTTPUpgrade-TLS
  local vl_hu_tls_inb='{
    "type": "vless",
    "tag": "vless-hu-tls-sb",
    "listen": "::",
    "listen_port": '"${port_vl_hu_tls:-443}"',
    "users": [
      {
        "uuid": "'"${uuid_vl_hu}"'"
      }
    ],
    "transport": {
      "type": "httpupgrade",
      "path": "/'"${uuid_vl_hu}"'"
    },
    "tls": {
      "enabled": '"$(proto_tls vless-hu-tls-sb)"',
      "server_name": "'"${ym_domain}"'",
      "certificate_path": "'"${certificatec}"'",
      "key_path": "'"${certificatep}"'"
    }
  }'

  # VMess-WS
  local vm_ws_inb='{
    "type": "vmess",
    "tag": "vmess-ws-sb",
    "listen": "::",
    "listen_port": '"${port_vm_ws:-80}"',
    "users": [
      {
        "uuid": "'"${uuid_vm_ws}"'",
        "alterId": 0
      }
    ],
    "transport": {
      "type": "ws",
      "path": "/'"${uuid_vm_ws}"'",
      "max_early_data": 2048,
      "early_data_header_name": "Sec-WebSocket-Protocol"
    },
    "tls": {
      "enabled": false
    }
  }'

  # VMess-WS-TLS
  local vm_ws_tls_inb='{
    "type": "vmess",
    "tag": "vmess-ws-tls-sb",
    "listen": "::",
    "listen_port": '"${port_vm_ws_tls:-443}"',
    "users": [
      {
        "uuid": "'"${uuid_vm_ws_tls}"'",
        "alterId": 0
      }
    ],
    "transport": {
      "type": "ws",
      "path": "/'"${uuid_vm_ws_tls}"'",
      "max_early_data": 2048,
      "early_data_header_name": "Sec-WebSocket-Protocol"
    },
    "tls": {
      "enabled": '"$(proto_tls vmess-ws-tls-sb)"',
      "server_name": "'"${ym_domain}"'",
      "certificate_path": "'"${certificatec}"'",
      "key_path": "'"${certificatep}"'"
    }
  }'

  # VMess-HTTPUpgrade-TLS
  local vm_hu_tls_inb='{
    "type": "vmess",
    "tag": "vmess-hu-tls-sb",
    "listen": "::",
    "listen_port": '"${port_vm_hu_tls:-443}"',
    "users": [
      {
        "uuid": "'"${uuid_vm_hu_tls}"'",
        "alterId": 0
      }
    ],
    "transport": {
      "type": "httpupgrade",
      "path": "/'"${uuid_vm_hu_tls}"'"
    },
    "tls": {
      "enabled": '"$(proto_tls vmess-hu-tls-sb)"',
      "server_name": "'"${ym_domain}"'",
      "certificate_path": "'"${certificatec}"'",
      "key_path": "'"${certificatep}"'"
    }
  }'

  # Trojan-TLS
  local tr_tls_inb='{
    "type": "trojan",
    "tag": "trojan-tls-sb",
    "listen": "::",
    "listen_port": '"${port_tr_tls:-443}"',
    "users": [
      {
        "password": "'"${uuid_tr_tls}"'"
      }
    ],
    "tls": {
      "enabled": true,
      "server_name": "'"${ym_domain}"'",
      "certificate_path": "'"${certificatec}"'",
      "key_path": "'"${certificatep}"'"
    }
  }'

  # Trojan-WS-TLS
  local tr_ws_tls_inb='{
    "type": "trojan",
    "tag": "trojan-ws-tls-sb",
    "listen": "::",
    "listen_port": '"${port_tr_ws_tls:-443}"',
    "users": [
      {
        "password": "'"${uuid_tr_ws_tls}"'"
      }
    ],
    "transport": {
      "type": "ws",
      "path": "/'"${uuid_tr_ws_tls}"'",
      "max_early_data": 2048,
      "early_data_header_name": "Sec-WebSocket-Protocol"
    },
    "tls": {
      "enabled": '"$(proto_tls trojan-ws-tls-sb)"',
      "server_name": "'"${ym_domain}"'",
      "certificate_path": "'"${certificatec}"'",
      "key_path": "'"${certificatep}"'"
    }
  }'

  # Trojan-HTTPUpgrade-TLS
  local tr_hu_tls_inb='{
    "type": "trojan",
    "tag": "trojan-hu-tls-sb",
    "listen": "::",
    "listen_port": '"${port_tr_hu_tls:-443}"',
    "users": [
      {
        "password": "'"${uuid_tr_hu_tls}"'"
      }
    ],
    "transport": {
      "type": "httpupgrade",
      "path": "/'"${uuid_tr_hu_tls}"'"
    },
    "tls": {
      "enabled": '"$(proto_tls trojan-hu-tls-sb)"',
      "server_name": "'"${ym_domain}"'",
      "certificate_path": "'"${certificatec}"'",
      "key_path": "'"${certificatep}"'"
    }
  }'

  # Shadowsocks
  local ss_inb='{
    "type": "shadowsocks",
    "tag": "shadowsocks-sb",
    "listen": "::",
    "listen_port": '"${port_ss:-8388}"',
    "method": "'"${ss_method:-2022-blake3-aes-128-gcm}"'",
    "password": "'"${ss_password}"'"
  }'

  # Hysteria 2
  local hy2_inb='{
    "type": "hysteria2",
    "tag": "hy2-sb",
    "listen": "::",
    "listen_port": '"${port_hy2:-443}"',
    "users": [
      {
        "password": "'"${uuid_hy2}"'"
      }
    ],
    "ignore_client_bandwidth": false,
    "tls": {
      "enabled": true,
      "alpn": ["h3"],
      "certificate_path": "'"${certificatec}"'",
      "key_path": "'"${certificatep}"'"
    }
  }'

  # Tuic-v5
  local tu_inb='{
    "type": "tuic",
    "tag": "tuic5-sb",
    "listen": "::",
    "listen_port": '"${port_tu:-443}"',
    "users": [
      {
        "uuid": "'"${uuid_tu}"'",
        "password": "'"${uuid_tu}"'"
      }
    ],
    "congestion_control": "bbr",
    "tls": {
      "enabled": true,
      "alpn": ["h3"],
      "certificate_path": "'"${certificatec}"'",
      "key_path": "'"${certificatep}"'"
    }
  }'

  # AnyTLS
  local an_inb='{
    "type": "anytls",
    "tag": "anytls-sb",
    "listen": "::",
    "listen_port": '"${port_an:-443}"',
    "users": [
      {
        "password": "'"${uuid_an}"'"
      }
    ],
    "padding_scheme": [],
    "tls": {
      "enabled": true,
      "certificate_path": "'"${certificatec}"'",
      "key_path": "'"${certificatep}"'"
    }
  }'

  # VMess-TCP
  local vm_tcp_inb='{
    "type": "vmess",
    "tag": "vmess-tcp-sb",
    "listen": "::",
    "listen_port": '"${port_vm_tcp:-8080}"',
    "users": [
      {
        "uuid": "'"${uuid_vm_tcp}"'",
        "alterId": 0
      }
    ],
    "tls": {
      "enabled": false
    }
  }'

  # VMess-HTTP
  local vm_http_inb='{
    "type": "vmess",
    "tag": "vmess-http-sb",
    "listen": "::",
    "listen_port": '"${port_vm_http:-8081}"',
    "users": [
      {
        "uuid": "'"${uuid_vm_http}"'",
        "alterId": 0
      }
    ],
    "transport": {
      "type": "http"
    },
    "tls": {
      "enabled": false
    }
  }'

  # VMess-QUIC
  local vm_quic_inb='{
    "type": "vmess",
    "tag": "vmess-quic-sb",
    "listen": "::",
    "listen_port": '"${port_vm_quic:-443}"',
    "users": [
      {
        "uuid": "'"${uuid_vm_quic}"'",
        "alterId": 0
      }
    ],
    "transport": {
      "type": "quic"
    },
    "tls": {
      "enabled": true,
      "alpn": ["h3"],
      "certificate_path": "'"${certificatec}"'",
      "key_path": "'"${certificatep}"'"
    }
  }'

  # VMess-H2-TLS
  local vm_h2_tls_inb='{
    "type": "vmess",
    "tag": "vmess-h2-tls-sb",
    "listen": "::",
    "listen_port": '"${port_vm_h2_tls:-443}"',
    "users": [
      {
        "uuid": "'"${uuid_vm_h2_tls}"'",
        "alterId": 0
      }
    ],
    "transport": {
      "type": "http",
      "path": "/'"${uuid_vm_h2_tls}"'"
    },
    "tls": {
      "enabled": true,
      "server_name": "'"${ym_domain}"'",
      "certificate_path": "'"${certificatec}"'",
      "key_path": "'"${certificatep}"'"
    }
  }'

  # VLESS-H2-TLS
  local vl_h2_tls_inb='{
    "type": "vless",
    "tag": "vless-h2-tls-sb",
    "listen": "::",
    "listen_port": '"${port_vl_h2_tls:-443}"',
    "users": [
      {
        "uuid": "'"${uuid_vl_h2}"'"
      }
    ],
    "transport": {
      "type": "http",
      "path": "/'"${uuid_vl_h2}"'"
    },
    "tls": {
      "enabled": true,
      "server_name": "'"${ym_domain}"'",
      "certificate_path": "'"${certificatec}"'",
      "key_path": "'"${certificatep}"'"
    }
  }'

  # Trojan-H2-TLS
  local tr_h2_tls_inb='{
    "type": "trojan",
    "tag": "trojan-h2-tls-sb",
    "listen": "::",
    "listen_port": '"${port_tr_h2_tls:-443}"',
    "users": [
      {
        "password": "'"${uuid_tr_h2_tls}"'"
      }
    ],
    "transport": {
      "type": "http",
      "path": "/'"${uuid_tr_h2_tls}"'"
    },
    "tls": {
      "enabled": true,
      "server_name": "'"${ym_domain}"'",
      "certificate_path": "'"${certificatec}"'",
      "key_path": "'"${certificatep}"'"
    }
  }'

  # VLESS-HTTP2-REALITY
  local vl_h2_re_inb='{
    "type": "vless",
    "tag": "vless-h2-reality-sb",
    "listen": "::",
    "listen_port": '"${port_vl_h2_re:-443}"',
    "users": [
      {
        "uuid": "'"${uuid_vl_h2_re}"'"
      }
    ],
    "transport": {
      "type": "http",
      "path": "/'"${uuid_vl_h2_re}"'"
    },
    "tls": {
      "enabled": true,
      "server_name": "'"${ym_vl_re:-www.samsung.com}"'",
      "reality": {
        "enabled": true,
        "handshake": {
          "server": "'"${ym_vl_re:-www.samsung.com}"'",
          "server_port": 443
        },
        "private_key": "'"${private_key}"'",
        "short_id": ["'"${short_id}"'"]
      }
    }
  }'

  # Socks
  local socks_inb='{
    "type": "socks",
    "tag": "socks-sb",
    "listen": "::",
    "listen_port": '"${port_socks:-1080}"',
    "users": [
      {
        "username": "'"${socks_username}"'",
        "password": "'"${socks_password}"'"
      }
    ]
  }'

  # Base 1.11+ json
  local config_json='{
    "log": {
      "disabled": false,
      "level": "info",
      "timestamp": true
    },
    "dns": {
      "servers": [
        {
          "tag": "remote-dns",
          "type": "udp",
          "server": "1.1.1.1"
        }
      ],
      "rules": [],
      "strategy": "'"${ipv}"'"
    },
    "inbounds": [],
    "endpoints": [
      {
        "type": "wireguard",
        "tag": "warp-out",
        "address": [
          "172.16.0.2/32",
          "'"${v6}/128"'"
        ],
        "private_key": "'"${pvk}"'",
        "peers": [
          {
            "address": "'"${endip}"'",
            "port": '"${endport:-2408}"',
            "public_key": "bmXOC+F1FxEMF9dyiK2H5/1SUtzH0JuVo51h2wPfgyo=",
            "allowed_ips": [
              "0.0.0.0/0",
              "::/0"
            ],
            "reserved": '"${res}"'
          }
        ]
      }
    ],
    "outbounds": [
      {
        "type": "direct",
        "tag": "direct"
      },
      {
        "type": "socks",
        "tag": "socks-out",
        "server": "127.0.0.1",
        "server_port": 40000,
        "version": "5"
      },
      {
        "type": "direct",
        "tag": "vps-outbound-v4"
      },
      {
        "type": "direct",
        "tag": "vps-outbound-v6"
      }
    ],
    "route": {
      "rules": [
        {
          "action": "sniff"
        },
        {
          "action": "resolve"
        },
        {
          "domain_suffix": ["DuolaD"],
          "outbound": "socks-out"
        },
        {
          "domain_suffix": ["DuolaD"],
          "outbound": "warp-out"
        },
        {
          "outbound": "direct",
          "network": "udp,tcp"
        }
      ],
      "default_domain_resolver": "remote-dns"
    }
  }'

  # Default initializations if not set
  : ${use_vl_re:=true}
  : ${use_vl_ws_tls:=false}
  : ${use_vl_hu_tls:=false}
  : ${use_vm_ws:=false}
  : ${use_vm_ws_tls:=false}
  : ${use_vm_hu_tls:=false}
  : ${use_tr_tls:=false}
  : ${use_tr_ws_tls:=false}
  : ${use_tr_hu_tls:=false}
  : ${use_ss:=false}
  : ${use_hy2:=false}
  : ${use_tu:=false}
  : ${use_an:=false}
  : ${use_vm_tcp:=false}
  : ${use_vm_http:=false}
  : ${use_vm_quic:=false}
  : ${use_vm_h2_tls:=false}
  : ${use_vl_h2_tls:=false}
  : ${use_tr_h2_tls:=false}
  : ${use_vl_h2_re:=false}
  : ${use_socks:=false}

  # Dynamically add selected inbounds
  if [[ "$use_vl_re" == "true" ]]; then
    config_json=$(echo "$config_json" | jq --argjson inb "$vl_re_inb" '.inbounds += [$inb]')
  fi
  if [[ "$use_vl_ws_tls" == "true" ]]; then
    config_json=$(echo "$config_json" | jq --argjson inb "$vl_ws_tls_inb" '.inbounds += [$inb]')
  fi
  if [[ "$use_vl_hu_tls" == "true" ]]; then
    config_json=$(echo "$config_json" | jq --argjson inb "$vl_hu_tls_inb" '.inbounds += [$inb]')
  fi
  if [[ "$use_vm_ws" == "true" ]]; then
    config_json=$(echo "$config_json" | jq --argjson inb "$vm_ws_inb" '.inbounds += [$inb]')
  fi
  if [[ "$use_vm_ws_tls" == "true" ]]; then
    config_json=$(echo "$config_json" | jq --argjson inb "$vm_ws_tls_inb" '.inbounds += [$inb]')
  fi
  if [[ "$use_vm_hu_tls" == "true" ]]; then
    config_json=$(echo "$config_json" | jq --argjson inb "$vm_hu_tls_inb" '.inbounds += [$inb]')
  fi
  if [[ "$use_tr_tls" == "true" ]]; then
    config_json=$(echo "$config_json" | jq --argjson inb "$tr_tls_inb" '.inbounds += [$inb]')
  fi
  if [[ "$use_tr_ws_tls" == "true" ]]; then
    config_json=$(echo "$config_json" | jq --argjson inb "$tr_ws_tls_inb" '.inbounds += [$inb]')
  fi
  if [[ "$use_tr_hu_tls" == "true" ]]; then
    config_json=$(echo "$config_json" | jq --argjson inb "$tr_hu_tls_inb" '.inbounds += [$inb]')
  fi
  if [[ "$use_ss" == "true" ]]; then
    config_json=$(echo "$config_json" | jq --argjson inb "$ss_inb" '.inbounds += [$inb]')
  fi
  if [[ "$use_hy2" == "true" ]]; then
    config_json=$(echo "$config_json" | jq --argjson inb "$hy2_inb" '.inbounds += [$inb]')
  fi
  if [[ "$use_tu" == "true" ]]; then
    config_json=$(echo "$config_json" | jq --argjson inb "$tu_inb" '.inbounds += [$inb]')
  fi
  if [[ "$use_an" == "true" ]]; then
    config_json=$(echo "$config_json" | jq --argjson inb "$an_inb" '.inbounds += [$inb]')
  fi
  if [[ "$use_vm_tcp" == "true" ]]; then
    config_json=$(echo "$config_json" | jq --argjson inb "$vm_tcp_inb" '.inbounds += [$inb]')
  fi
  if [[ "$use_vm_http" == "true" ]]; then
    config_json=$(echo "$config_json" | jq --argjson inb "$vm_http_inb" '.inbounds += [$inb]')
  fi
  if [[ "$use_vm_quic" == "true" ]]; then
    config_json=$(echo "$config_json" | jq --argjson inb "$vm_quic_inb" '.inbounds += [$inb]')
  fi
  if [[ "$use_vm_h2_tls" == "true" ]]; then
    config_json=$(echo "$config_json" | jq --argjson inb "$vm_h2_tls_inb" '.inbounds += [$inb]')
  fi
  if [[ "$use_vl_h2_tls" == "true" ]]; then
    config_json=$(echo "$config_json" | jq --argjson inb "$vl_h2_tls_inb" '.inbounds += [$inb]')
  fi
  if [[ "$use_tr_h2_tls" == "true" ]]; then
    config_json=$(echo "$config_json" | jq --argjson inb "$tr_h2_tls_inb" '.inbounds += [$inb]')
  fi
  if [[ "$use_vl_h2_re" == "true" ]]; then
    config_json=$(echo "$config_json" | jq --argjson inb "$vl_h2_re_inb" '.inbounds += [$inb]')
  fi
  if [[ "$use_socks" == "true" ]]; then
    config_json=$(echo "$config_json" | jq --argjson inb "$socks_inb" '.inbounds += [$inb]')
  fi

  # Post-process config_json to preserve custom certificate paths
  local local_proto_tags=("vless-reality-sb" "vless-ws-tls-sb" "vless-hu-tls-sb" "vless-h2-tls-sb" "vless-h2-reality-sb" "vmess-ws-sb" "vmess-ws-tls-sb" "vmess-hu-tls-sb" "vmess-tcp-sb" "vmess-http-sb" "vmess-quic-sb" "vmess-h2-tls-sb" "trojan-tls-sb" "trojan-ws-tls-sb" "trojan-hu-tls-sb" "trojan-h2-tls-sb" "shadowsocks-sb" "hy2-sb" "tuic5-sb" "anytls-sb" "socks-sb")
  local tag
  for tag in "${local_proto_tags[@]}"; do
    local f_conf="$SBFOLDER/conf/${tag}.json"
    if [[ -f "$f_conf" ]]; then
      local cpath=$(jq -r '.inbounds[0].tls.certificate_path // empty' "$f_conf")
      local kpath=$(jq -r '.inbounds[0].tls.key_path // empty' "$f_conf")
      if [[ -n "$cpath" && "$cpath" != "null" ]]; then
        local jq_filter='(.inbounds[] | select(.tag == $tag) | .tls) |= (.certificate_path = $cert | .key_path = $key)'
        config_json=$(echo "$config_json" | jq --arg tag "$tag" --arg cert "$cpath" --arg key "$kpath" "$jq_filter")
      fi
      # 保留自定义的路径和 TUIC 密码
      config_json=$(echo "$config_json" | jq --arg tag "$tag" --argjson old "$(jq '.inbounds[0]' "$f_conf")" '
        (.inbounds[] | select(.tag == $tag)) |= (
          (if .transport.path and $old.transport.path then .transport.path = $old.transport.path else . end)
          | (if .type == "tuic" and .users[0].uuid == $old.users[0].uuid then .users = $old.users else . end))')
    fi
  done

  # 反代的协议只监听本机，避免绕过 Caddy 从公网直接连接后端端口
  for tag in "${CADDY_PROTO_TAGS[@]}"; do
    [[ "$(get_proto_mode "$tag")" == "caddy" ]] || continue
    config_json=$(jq --arg tag "$tag" '(.inbounds[] | select(.tag == $tag) | .listen) = "127.0.0.1"' <<< "$config_json")
  done

  # 已有配置时 (新增/删除协议) 只替换 inbounds，保留原有的出站、DNS、分流规则、IP 优先级与 WARP 设置
  if [[ -f "$SBFOLDER/sb.json" && -f "$SBFOLDER/config.json" ]]; then
    local merged_json=$(jq -n --argjson new "$config_json" --argjson old "$(strip_json_comments "$SBFOLDER/config.json")" '
      if ($old.outbounds | type) == "array" and ($old.route.rules | type) == "array"
      then $old + {inbounds: $new.inbounds} else $new end' 2>/dev/null)
    [[ -n "$merged_json" ]] && config_json="$merged_json"
  fi

  echo "$config_json" > "$SBFOLDER/sb.json"
  prune_orphaned_rule_sets
  sync_configs_from_sb_json
}

get_free_acme_port() {
  local port=9999
  if [[ -n $(ss -tunlp | grep -w tcp | awk '{print $5}' | sed 's/.*://g' | grep -w "$port") ]] || \
     [[ -n $(ss -tunlp | grep -w udp | awk '{print $5}' | sed 's/.*://g' | grep -w "$port") ]]; then
    while true; do
      port=$(shuf -i 10000-65535 -n 1)
      if [[ -z $(ss -tunlp | grep -w tcp | awk '{print $5}' | sed 's/.*://g' | grep -w "$port") ]] && \
         [[ -z $(ss -tunlp | grep -w udp | awk '{print $5}' | sed 's/.*://g' | grep -w "$port") ]]; then
        break
      fi
    done
  fi
  echo "$port"
}

# --- Caddy Helper Functions ---
# 旧版安装时没有生成 self_cert.pem，用当前的自签证书补上，证书指纹不变
restore_self_cert() {
  [[ -s /var/Sing-Box-DuolaD/self_cert.pem && -s /var/Sing-Box-DuolaD/self_private.key ]] && return 1
  [[ "$(cat /var/Sing-Box-DuolaD/cert_type.log 2>/dev/null || echo "self")" == "self" ]] || return 1
  [[ -s /var/Sing-Box-DuolaD/cert.pem && -s /var/Sing-Box-DuolaD/private.key ]] || return 1
  cp -f /var/Sing-Box-DuolaD/cert.pem /var/Sing-Box-DuolaD/self_cert.pem && \
  cp -f /var/Sing-Box-DuolaD/private.key /var/Sing-Box-DuolaD/self_private.key
}

# 恢复因缺少自签证书而启动失败的 Caddy；用户主动停止服务时不会启动
repair_caddy_self_cert() {
  [[ -f /usr/local/bin/caddy ]] || return 0
  grep -q "/self_cert.pem" /etc/caddy/Caddyfile 2>/dev/null || return 0
  local restored=false
  restore_self_cert && restored=true
  if command -v apk >/dev/null 2>&1; then
    if $restored && rc-service sing-box status 2>/dev/null | grep -q "started"; then
      rc-service caddy restart >/dev/null 2>&1
    fi
  elif systemctl is-failed --quiet caddy 2>/dev/null && systemctl is-active --quiet sing-box 2>/dev/null; then
    systemctl restart caddy >/dev/null 2>&1
  fi
}

# acme.sh 续期后执行的命令 (由 sh 运行，参数为 ip 或 domain)
# cert.pem 可能已换成其他类型的证书，只有它与续期的证书属于同一域名或 IP 时才更新
# 证书内容变了但 Caddyfile 没变，reload 不会生效，需要重启 Caddy
cert_reload_cmd() {
  local cmd='sb_san() { openssl x509 -noout -text -in "$1" 2>/dev/null | grep -A1 "Subject Alternative Name" | tail -n 1 | tr -d " " | tr "," "\n" | sort; }; '
  cmd+='if [ ! -s @D/cert.pem ] || { ! cmp -s @D/cert.pem @D/self_cert.pem && [ "$(sb_san @D/cert.pem)" = "$(sb_san @D/@T_cert.pem)" ]; }; then '
  cmd+='cp -f @D/@T_cert.pem @D/cert.pem; cp -f @D/@T_private.key @D/private.key; fi; '
  cmd+='if /usr/local/bin/caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile >/dev/null 2>&1; then { systemctl is-active --quiet caddy 2>/dev/null && systemctl restart caddy 2>/dev/null; } || { rc-service caddy status 2>/dev/null | grep -q started && rc-service caddy restart 2>/dev/null; } || true; fi; '
  cmd+='{ systemctl is-active --quiet sing-box 2>/dev/null && systemctl restart sing-box 2>/dev/null; } || { rc-service sing-box status 2>/dev/null | grep -q started && rc-service sing-box restart 2>/dev/null; } || true'
  cmd="${cmd//@D//var/Sing-Box-DuolaD}"
  printf '%s' "${cmd//@T/$1}"
}

# 颁发者与使用者相同即为自签证书
is_self_signed_file() {
  [[ -s "$1" ]] || return 1
  local subject=$(openssl x509 -noout -subject -in "$1" 2>/dev/null)
  local issuer=$(openssl x509 -noout -issuer -in "$1" 2>/dev/null)
  [[ -n "$issuer" && "${subject#*=}" == "${issuer#*=}" ]]
}

# 让记录的域名与已部署的域名证书一致；有改动时返回 0
sync_cert_domain() {
  local cert="/var/Sing-Box-DuolaD/domain_cert.pem" names cur
  [[ -s "$cert" ]] && ! is_self_signed_file "$cert" || return 1
  names=$(openssl x509 -noout -text -in "$cert" 2>/dev/null | grep -A1 "Subject Alternative Name" | tail -n 1 | tr ',' '\n' | sed -n 's/^ *DNS://p')
  [[ -n "$names" ]] || return 1
  cur=$(cat /var/Sing-Box-DuolaD/domain.log 2>/dev/null)
  grep -qxF -- "$cur" <<< "$names" && return 1
  cur=$(grep '^\*\.' <<< "$names" | head -n 1)
  [[ -z "$cur" ]] && cur=$(head -n 1 <<< "$names")
  echo "$cur" > /var/Sing-Box-DuolaD/domain.log
}

# 列出 acme.sh 中会写入 ip_cert.pem 或 domain_cert.pem 的续期配置 (参数为 ip 或 domain)
list_cert_confs() {
  grep -l "^Le_RealFullChainPath='/var/Sing-Box-DuolaD/${1}_cert\.pem'" ~/.acme.sh/*/*.conf 2>/dev/null
}

# 停止其他域名或 IP 的续期，避免它们续期后覆盖当前证书；第二个参数为要保留的名称，留空则全部停止
drop_cert_renewals() {
  local conf name
  while IFS= read -r conf; do
    name=$(basename "$conf" .conf)
    [[ -z "$conf" || "$name" == "$2" ]] && continue
    if [[ "${conf%/*}" == *_ecc ]]; then
      ~/.acme.sh/acme.sh --remove -d "$name" --ecc >/dev/null 2>&1 < /dev/null
    else
      ~/.acme.sh/acme.sh --remove -d "$name" >/dev/null 2>&1 < /dev/null
    fi
  done <<< "$(list_cert_confs "$1")"
}

# 修正旧版安装的证书续期：
# 1. Caddy 自动占用 80 端口做跳转，acme.sh 续期时无法监听，需要让出端口
# 2. 续期命令使用 reload，无法让 Caddy 换上新证书，还会覆盖其他类型的默认证书，需要更新
# 3. 被证书菜单误覆盖的 IP 或域名证书，需要恢复
# 4. 换过域名或 IP 后，旧证书仍会续期并覆盖当前证书，只保留当前部署的那一份
# 5. 单独绑定的证书在旧版不生效，Caddy 也只加载了其中一种证书
migrate_cert_renewal() {
  local conf type old new free_port_80=false need_restart=false
  local binds=/var/Sing-Box-DuolaD/proto_certs.log
  # 9 种反代协议的绑定全部相同，来自旧版的“切换当前全部协议”，改为跟随默认证书
  if [[ $(grep -c . "$binds" 2>/dev/null) -eq 9 && $(cut -d: -f2 "$binds" | sort -u | wc -l) -eq 1 ]]; then
    rm -f "$binds"
  fi
  if [[ -f /usr/local/bin/caddy ]] && grep -q "reverse_proxy" /etc/caddy/Caddyfile 2>/dev/null && \
     ! grep -q "auto_https disable_redirects" /etc/caddy/Caddyfile; then
    write_caddyfile
    free_port_80=true
    need_restart=true
  fi

  if sync_cert_domain && [[ -f /etc/caddy/Caddyfile ]]; then
    write_caddyfile
    need_restart=true
  fi

  for type in ip domain; do
    [[ $(list_cert_confs "$type" | wc -l) -gt 1 ]] || continue
    while IFS= read -r conf; do
      if cmp -s "${conf%/*}/fullchain.cer" "/var/Sing-Box-DuolaD/${type}_cert.pem"; then
        drop_cert_renewals "$type" "$(basename "$conf" .conf)"
        break
      fi
    done <<< "$(list_cert_confs "$type")"
  done

  for conf in ~/.acme.sh/*/*.conf; do
    [[ -f "$conf" ]] || continue
    grep -qE "^Le_RealFullChainPath='/var/Sing-Box-DuolaD/(ip|domain)_cert\.pem'" "$conf" || continue
    type="domain"
    grep -q "^Le_RealFullChainPath='/var/Sing-Box-DuolaD/ip_cert\.pem'" "$conf" && type="ip"
    # 旧版打开证书菜单时可能用自签证书覆盖了这张证书，从 acme.sh 保存的原件恢复
    # 换过域名或 IP 时会有多份原件，无法确定用哪一份，不自动恢复
    if is_self_signed_file "/var/Sing-Box-DuolaD/${type}_cert.pem" && \
       [[ -s "${conf%/*}/fullchain.cer" && -s "${conf%.conf}.key" ]] && \
       [[ $(list_cert_confs "$type" | wc -l) -eq 1 ]]; then
      cp -f "${conf%/*}/fullchain.cer" "/var/Sing-Box-DuolaD/${type}_cert.pem"
      cp -f "${conf%.conf}.key" "/var/Sing-Box-DuolaD/${type}_private.key"
      need_restart=true
    fi
    # 申请时经 Caddy 的 80 端口转发，现在改回由 acme.sh 直接监听
    $free_port_80 && sed -i "/^Le_HTTPPort=/d" "$conf"
    old=$(sed -n "s/^Le_ReloadCmd='__ACME_BASE64__START_\(.*\)__ACME_BASE64__END_'$/\1/p" "$conf" | base64 -d 2>/dev/null)
    new=$(cert_reload_cmd "$type")
    [[ "$new" == "$old" ]] && continue
    [[ "$old" == *"reload caddy"* ]] && need_restart=true
    new=$(printf '%s' "$new" | base64 | tr -d '\n')
    sed -i "s|^Le_ReloadCmd=.*|Le_ReloadCmd='__ACME_BASE64__START_${new}__ACME_BASE64__END_'|" "$conf"
  done
  # 旧版只为正在使用的证书生成站点，补上其他已部署的证书
  if [[ -f /usr/local/bin/caddy ]] && grep -q "reverse_proxy" /etc/caddy/Caddyfile 2>/dev/null; then
    for type in self ip domain; do
      [[ -s "/var/Sing-Box-DuolaD/${type}_cert.pem" && -s "/var/Sing-Box-DuolaD/${type}_private.key" ]] || continue
      [[ "$type" == "domain" && ! -s /var/Sing-Box-DuolaD/domain.log ]] && continue
      grep -q "/${type}_cert.pem" /etc/caddy/Caddyfile && continue
      write_caddyfile
      need_restart=true
      break
    done
  fi
  $need_restart || return 0

  # 只重启正在运行的 Caddy，同时让之前续期的证书生效
  caddy_running && restart_caddy >/dev/null
  return 0
}

# 默认证书类型；记录的证书不存在时改用已部署的证书
default_cert_type() {
  local type=$(cat /var/Sing-Box-DuolaD/cert_type.log 2>/dev/null)
  if [[ -z "$type" ]] || [[ "$type" != "self" && ! -s "/var/Sing-Box-DuolaD/${type}_cert.pem" ]]; then
    type="self"
    [[ -s /var/Sing-Box-DuolaD/ip_cert.pem ]] && type="ip"
    [[ -s /var/Sing-Box-DuolaD/domain_cert.pem ]] && type="domain"
  fi
  echo "$type"
}

# 协议绑定的证书类型；没有单独绑定，或绑定的证书已不存在时使用默认证书
bound_cert_type() {
  local type=$(grep "^${1}:" /var/Sing-Box-DuolaD/proto_certs.log 2>/dev/null | tail -n 1 | cut -d: -f2)
  if [[ -n "$type" && -s "/var/Sing-Box-DuolaD/${type}_cert.pem" ]]; then
    echo "$type"
  else
    default_cert_type
  fi
}

# 协议实际使用的证书类型：反代协议看绑定记录，直连协议看配置里的证书文件
proto_cert_type() {
  local tag="$1" cpath type
  if [[ "$tag" =~ -(ws|hu|h2)-tls-sb$ && "$(get_proto_mode "$tag")" == "caddy" ]]; then
    bound_cert_type "$tag"
    return
  fi
  cpath=$(jq -r '.inbounds[0].tls.certificate_path // empty' "$SBFOLDER/conf/${tag}.json" 2>/dev/null)
  case "$cpath" in
    */self_cert.pem) echo "self"; return ;;
    */ip_cert.pem) echo "ip"; return ;;
    */domain_cert.pem) echo "domain"; return ;;
    */cert.pem)
      # 只改过预设时，cert.pem 与默认类型可能不同，以文件内容为准
      for type in self ip domain; do
        cmp -s "$cpath" "/var/Sing-Box-DuolaD/${type}_cert.pem" && echo "$type" && return
      done
      ;;
  esac
  default_cert_type
}

# 列出正在使用某类证书的协议
protos_using_cert() {
  local file tag
  for file in "$SBFOLDER/conf"/*.json; do
    jq -e '.inbounds[0].tls.certificate_path != null' "$file" >/dev/null 2>&1 || continue
    tag=$(basename "$file" .json)
    [[ "$(proto_cert_type "$tag")" == "$1" ]] && echo "$tag"
  done
}

# 生成 Caddyfile；新配置检查未通过时返回 1，原来的配置不变
write_caddyfile() {
  local clean_json=$(strip_json_comments "$SBFOLDER/sb.json")
  
  local ym_domain=$(cat /var/Sing-Box-DuolaD/domain.log 2>/dev/null)
  local acme_port=$(cat /var/Sing-Box-DuolaD/acme_port.log 2>/dev/null || echo "9999")

  local proxies=""

  local tag
  for tag in "${CADDY_PROTO_TAGS[@]}"; do
    local p_mode=$(get_proto_mode "$tag")
    [[ "$p_mode" == "direct" ]] && continue

    local port=$(echo "$clean_json" | jq -r ".inbounds[] | select(.tag == \"$tag\") | .listen_port // empty" 2>/dev/null | head -n 1)
    local path=$(echo "$clean_json" | jq -r ".inbounds[] | select(.tag == \"$tag\") | .transport.path // empty" 2>/dev/null | head -n 1)
    # 跳过 Caddyfile 无法使用的路径，以免影响其他节点
    valid_path "$path" || continue
    path="${path#/}"

    if [[ -n "$port" ]]; then
      local proxy_directive=""
      if [[ "$tag" =~ "-h2-tls" ]]; then
        proxy_directive="  reverse_proxy /$path https://127.0.0.1:$port {
    transport http {
      tls_insecure_skip_verify
    }
  }"
      else
        proxy_directive="  reverse_proxy /$path 127.0.0.1:$port"
      fi

      proxies="${proxies}${proxy_directive}
"
    fi
  done

  # Now write the Caddyfile!
  mkdir -p /etc/caddy
  local new_file=/etc/caddy/Caddyfile.new
  # 关闭自动跳转，把 80 端口留给 acme.sh 续期证书
  cat > "$new_file" <<EOF
{
  admin off
  auto_https disable_redirects
}
EOF

  if [[ -z "$proxies" ]]; then
    mv -f "$new_file" /etc/caddy/Caddyfile
    return
  fi
  restore_self_cert

  # 每个站点都包含全部路由，并加载所有已部署的证书，由 Caddy 按 SNI 选择
  # 这样更换协议绑定的证书后，之前导出的链接仍能连接
  local type tls_lines=""
  for type in ip self; do
    [[ -s "/var/Sing-Box-DuolaD/${type}_cert.pem" && -s "/var/Sing-Box-DuolaD/${type}_private.key" ]] || continue
    tls_lines+="  tls /var/Sing-Box-DuolaD/${type}_cert.pem /var/Sing-Box-DuolaD/${type}_private.key
"
  done

  # 1. 自签与 IP 证书共用一个站点；IP 证书在前，没有 SNI 时使用它
  if [[ -n "$tls_lines" ]]; then
    cat >> "$new_file" <<EOF

:443 {
${tls_lines}  reverse_proxy /.well-known/acme-challenge/* 127.0.0.1:$acme_port
$proxies}
EOF
  fi

  # 2. 域名证书
  if [[ -n "$ym_domain" && -s /var/Sing-Box-DuolaD/domain_cert.pem && -s /var/Sing-Box-DuolaD/domain_private.key ]]; then
    local caddy_domain_listen="$ym_domain:443"
    if [[ "$ym_domain" == \*.* ]]; then
      caddy_domain_listen="${ym_domain#*.}:443, $ym_domain:443"
    fi

    cat >> "$new_file" <<EOF

$caddy_domain_listen {
  tls /var/Sing-Box-DuolaD/domain_cert.pem /var/Sing-Box-DuolaD/domain_private.key
  reverse_proxy /.well-known/acme-challenge/* 127.0.0.1:$acme_port
$proxies}
EOF
  fi

  # 检查通过才替换，否则保留原来的配置
  if [[ -f /usr/local/bin/caddy ]] && ! check_caddyfile "$new_file"; then
    rm -f "$new_file"
    caddy_ok=false
    return 1
  fi
  mv -f "$new_file" /etc/caddy/Caddyfile
}

select_ip_cert_mode() {
  local server_ip=$(get_server_ip)
  local v4_addr=$(cat "$SBFOLDER/v4.log" 2>/dev/null)
  local v6_addr=$(cat "$SBFOLDER/v6.log" 2>/dev/null)

  if [[ -z "$v4_addr" ]]; then
    v4_addr=$(get_public_ipv4)
  fi
  if [[ -z "$v6_addr" ]]; then
    v6_addr=$(get_public_ipv6)
  fi

  local mode="v4"
  if [[ "$server_ip" == "dual" || (-n "$v4_addr" && -n "$v6_addr") ]]; then
    echo
    green "检测到当前服务器为 IPv4 + IPv6 双栈网络，请选择纯 IP 证书申请类型："
    yellow "1: 为双栈 IP (IPv4 + IPv6) 共同申请证书 (回车默认)"
    yellow "2: 仅为 IPv4 地址 (${v4_addr:-IPv4}) 申请证书"
    yellow "3: 仅为 IPv6 地址 (${v6_addr:-IPv6}) 申请证书"
    readp "请选择【1-3】 (默认 1):" ip_choice
    case "$ip_choice" in
      2) mode="v4" ;;
      3) mode="v6" ;;
      *) mode="dual" ;;
    esac
  elif [[ -n "$v6_addr" && -z "$v4_addr" ]]; then
    mode="v6"
  else
    mode="v4"
  fi

  mkdir -p /var/Sing-Box-DuolaD
  echo "$mode" > /var/Sing-Box-DuolaD/ip_cert_mode.log
}

setup_caddy_cert() {
  echo "$cert_type" > /var/Sing-Box-DuolaD/cert_type.log
  mkdir -p /var/Sing-Box-DuolaD
  
  if [[ "$cert_type" == "self" ]]; then
    local self_dom=$(get_self_domain)
    blue "正在生成自签证书 (伪装域名: $self_dom)..."
    generate_self_signed_cert /var/Sing-Box-DuolaD/private.key /var/Sing-Box-DuolaD/cert.pem "$self_dom"
    # Caddy 使用独立的自签证书文件，每次生成后都要同步
    cp -f /var/Sing-Box-DuolaD/cert.pem /var/Sing-Box-DuolaD/self_cert.pem
    cp -f /var/Sing-Box-DuolaD/private.key /var/Sing-Box-DuolaD/self_private.key
    cp -f /var/Sing-Box-DuolaD/private.key "$SBFOLDER/private.key" 2>/dev/null
    cp -f /var/Sing-Box-DuolaD/cert.pem "$SBFOLDER/cert.pem" 2>/dev/null
    cp -f /var/Sing-Box-DuolaD/ca.pem "$SBFOLDER/ca.pem" 2>/dev/null
    is_self_signed=true
    tls_sni="$self_dom"
    ym_domain="$self_dom"
    certificatec="/var/Sing-Box-DuolaD/cert.pem"
    certificatep="/var/Sing-Box-DuolaD/private.key"
  elif [[ "$cert_type" == "ip" ]]; then
    if [[ ! -f /var/Sing-Box-DuolaD/ip_cert_mode.log ]]; then
      select_ip_cert_mode
    fi
    local ip_mode=$(cat /var/Sing-Box-DuolaD/ip_cert_mode.log 2>/dev/null || echo "v4")
    local v4_addr=$(cat "$SBFOLDER/v4.log" 2>/dev/null)
    local v6_addr=$(cat "$SBFOLDER/v6.log" 2>/dev/null)
    
    if [[ -z "$v4_addr" && "$ip_mode" != "v6" ]]; then
      v4_addr=$(get_public_ipv4)
    fi
    if [[ -z "$v6_addr" && "$ip_mode" != "v4" ]]; then
      v6_addr=$(get_public_ipv6)
    fi
    local acme_ip_args=""
    local main_ip=""

    if [[ "$ip_mode" == "dual" && -n "$v4_addr" && -n "$v6_addr" ]]; then
      acme_ip_args="-d $v4_addr -d $v6_addr"
      main_ip="$v4_addr"
      blue "正在使用 acme.sh 申请双栈 IP 证书 ($v4_addr 和 $v6_addr)..."
    elif [[ "$ip_mode" == "v6" && -n "$v6_addr" ]]; then
      acme_ip_args="-d $v6_addr"
      main_ip="$v6_addr"
      blue "正在使用 acme.sh 申请 IPv6 证书 ($v6_addr)..."
    else
      local target_v4="${v4_addr:-$(get_server_ip)}"
      acme_ip_args="-d $target_v4"
      main_ip="$target_v4"
      blue "正在使用 acme.sh 申请 IPv4 证书 ($target_v4)..."
    fi
    
    if ! command -v ~/.acme.sh/acme.sh &>/dev/null; then
      blue "正在安装 acme.sh..."
      curl -s https://get.acme.sh | sh >/dev/null 2>&1
    fi
    
    local acme_port=$(get_free_acme_port)
    echo "$acme_port" > /var/Sing-Box-DuolaD/acme_port.log
    
    local acme_port_arg=""
    local listen_v6_arg=""
    if [[ "$ip_mode" == "dual" || "$ip_mode" == "v6" ]]; then
      listen_v6_arg="--listen-v6"
    fi
    if ss -tunlp | grep -q -E ":80\b"; then
      yellow "检测到 80 端口已被占用，将使用 Caddy 反代进行校验转发 (转发端口: $acme_port)..."
      acme_port_arg="--httpport $acme_port"
    fi
    
    ~/.acme.sh/acme.sh --set-default-ca --server letsencrypt --force > /dev/null 2>&1
    ~/.acme.sh/acme.sh --register-account -m "caddy_singbox@gmail.com" > /dev/null 2>&1
    
    ~/.acme.sh/acme.sh --issue \
        $acme_ip_args \
        --standalone \
        --server letsencrypt \
        --certificate-profile shortlived \
        --days 6 \
        $acme_port_arg \
        $listen_v6_arg \
        --force
        
    if [[ $? -eq 0 ]]; then
      ~/.acme.sh/acme.sh --installcert --force -d "$main_ip" \
          --key-file "/var/Sing-Box-DuolaD/ip_private.key" \
          --fullchain-file "/var/Sing-Box-DuolaD/ip_cert.pem" \
          --reloadcmd "$(cert_reload_cmd ip)"
      drop_cert_renewals ip "$main_ip"
      chmod 600 /var/Sing-Box-DuolaD/ip_private.key
      chmod 644 /var/Sing-Box-DuolaD/ip_cert.pem
      cp -f /var/Sing-Box-DuolaD/ip_private.key /var/Sing-Box-DuolaD/private.key 2>/dev/null
      cp -f /var/Sing-Box-DuolaD/ip_cert.pem /var/Sing-Box-DuolaD/cert.pem 2>/dev/null
      cp -f /var/Sing-Box-DuolaD/private.key "$SBFOLDER/private.key" 2>/dev/null
      cp -f /var/Sing-Box-DuolaD/cert.pem "$SBFOLDER/cert.pem" 2>/dev/null
      blue "IP 证书申请并安装成功！"
      is_self_signed=false
      tls_sni="$server_ip"
      ym_domain="$server_ip"
      certificatec="/var/Sing-Box-DuolaD/cert.pem"
      certificatep="/var/Sing-Box-DuolaD/private.key"
    else
      red "IP 证书申请失败！回退使用自签证书。"
      cert_type="self"
      setup_caddy_cert
    fi
  elif [[ "$cert_type" == "domain" ]]; then
    blue "正在使用 acme.sh 申请域名证书 ($ym_domain)..."
    if ! command -v ~/.acme.sh/acme.sh &>/dev/null; then
      blue "正在安装 acme.sh..."
      curl -s https://get.acme.sh | sh >/dev/null 2>&1
    fi
    
    local dns_prov=$(cat /var/Sing-Box-DuolaD/acme_provider.log 2>/dev/null)
    local issue_status=1
    local install_domain="$ym_domain"
    
    if [[ -n "$dns_prov" && -f /var/Sing-Box-DuolaD/dns_api.log ]]; then
      local api_info=$(cat /var/Sing-Box-DuolaD/dns_api.log 2>/dev/null)
      if [[ "$dns_prov" == "dns_cf" ]]; then
        local mode=$(echo "$api_info" | cut -d'|' -f2)
        if [[ "$mode" == "token" ]]; then
          export CF_Account_ID=$(echo "$api_info" | cut -d'|' -f3)
          export CF_Token=$(echo "$api_info" | cut -d'|' -f4)
        else
          export CF_Email=$(echo "$api_info" | cut -d'|' -f3)
          export CF_Key=$(echo "$api_info" | cut -d'|' -f4)
        fi
      elif [[ "$dns_prov" == "dns_dp" ]]; then
        export DP_Id=$(echo "$api_info" | cut -d'|' -f2)
        export DP_Key=$(echo "$api_info" | cut -d'|' -f3)
      elif [[ "$dns_prov" == "dns_ali" ]]; then
        export Ali_Key=$(echo "$api_info" | cut -d'|' -f2)
        export Ali_Secret=$(echo "$api_info" | cut -d'|' -f3)
      fi
      
      local issue_args=""
      if [[ "$ym_domain" == \*.* ]]; then
        local main_dom="${ym_domain#*.}"
        issue_args="-d $main_dom -d $ym_domain"
        install_domain="$main_dom"
      else
        issue_args="-d $ym_domain"
      fi
      
      blue "正在使用 acme.sh (DNS API 模式: $dns_prov) 申请域名证书 ($ym_domain)..."
      ~/.acme.sh/acme.sh --set-default-ca --server letsencrypt --force > /dev/null 2>&1
      ~/.acme.sh/acme.sh --register-account -m "caddy_singbox@gmail.com" > /dev/null 2>&1
      ~/.acme.sh/acme.sh --issue $issue_args --dns $dns_prov -k ec-256 --server letsencrypt --force
      issue_status=$?
    else
      local acme_port=$(get_free_acme_port)
      echo "$acme_port" > /var/Sing-Box-DuolaD/acme_port.log
      
      local acme_port_arg=""
      if ss -tunlp | grep -q -E ":80\b"; then
        yellow "检测到 80 端口已被占用，将使用 Caddy 反代进行校验转发 (转发端口: $acme_port)..."
        acme_port_arg="--httpport $acme_port"
      fi
      
      blue "正在使用 acme.sh (HTTP 独立/反代模式) 申请域名证书 ($ym_domain)..."
      ~/.acme.sh/acme.sh --set-default-ca --server letsencrypt --force > /dev/null 2>&1
      ~/.acme.sh/acme.sh --register-account -m "caddy_singbox@gmail.com" > /dev/null 2>&1
      ~/.acme.sh/acme.sh --issue -d "$ym_domain" --standalone --server letsencrypt $acme_port_arg --force
      issue_status=$?
    fi

    if [[ $issue_status -eq 0 ]]; then
      ~/.acme.sh/acme.sh --installcert --force -d "$install_domain" \
          --key-file "/var/Sing-Box-DuolaD/domain_private.key" \
          --fullchain-file "/var/Sing-Box-DuolaD/domain_cert.pem" \
          --reloadcmd "$(cert_reload_cmd domain)"
      drop_cert_renewals domain "$install_domain"
      chmod 600 /var/Sing-Box-DuolaD/domain_private.key
      chmod 644 /var/Sing-Box-DuolaD/domain_cert.pem
      cp -f /var/Sing-Box-DuolaD/domain_private.key /var/Sing-Box-DuolaD/private.key 2>/dev/null
      cp -f /var/Sing-Box-DuolaD/domain_cert.pem /var/Sing-Box-DuolaD/cert.pem 2>/dev/null
      cp -f /var/Sing-Box-DuolaD/private.key "$SBFOLDER/private.key" 2>/dev/null
      cp -f /var/Sing-Box-DuolaD/cert.pem "$SBFOLDER/cert.pem" 2>/dev/null
      blue "域名证书申请并安装成功！"
      is_self_signed=false
      tls_sni="$ym_domain"
      [[ "$ym_domain" == \*.* ]] && tls_sni="node.${ym_domain#*.}"
      certificatec="/var/Sing-Box-DuolaD/cert.pem"
      certificatep="/var/Sing-Box-DuolaD/private.key"
    else
      red "域名证书申请失败！回退使用自签证书。"
      cert_type="self"
      setup_caddy_cert
    fi
  fi
}

# 更换版本时，要同时换成官方 checksums.txt 中对应的 SHA-512
CADDY_VERSION="2.11.9"

caddy_sha512() {
  case "$1" in
    amd64) echo "0e85544340290a16ce4bfb76fe7d65e9de1bf3a6e67f5ccfff30b30d27ea4c73e078077b7bf3e58ae60b6b12e44327705287059c775bca5782e8ee85ea7edd75" ;;
    arm64) echo "9e5e76d7888542924de2c25353ae87c5f77e2a22c5b1198633cae13688922282e05383d142599205c88d8d80eee5e967d291214d7abce4835329a191b20dd6e0" ;;
    armv6) echo "bfd9b415660caccaf5efbba2a8828eb9e61e31609ee6a62d532e70ef1f419e2ba420fdfd1e16c13e4896c33557813f87fddc849de57400eac34c4635f413bc0c" ;;
  esac
}

installed_caddy_version() {
  /usr/local/bin/caddy version 2>/dev/null | head -n 1 | sed 's/^v//; s/[^0-9.].*//'
}

# 已安装的 Caddy 比脚本指定的版本旧
caddy_outdated() {
  local cur=$(installed_caddy_version)
  [[ -n "$cur" && "$cur" != "$CADDY_VERSION" && "$(printf '%s\n' "$cur" "$CADDY_VERSION" | sort -V | head -n 1)" == "$cur" ]]
}

# 下载 Caddy 到 $1，SHA-512 与官方公布的一致才使用
download_caddy() {
  local arch="$cpu" tmp url sum
  [[ "$cpu" == "armv7" ]] && arch="armv6"
  url="https://github.com/caddyserver/caddy/releases/download/v${CADDY_VERSION}/caddy_${CADDY_VERSION}_linux_${arch}.tar.gz"
  tmp=$(mktemp -d) || return 1
  blue "正在下载 Caddy v${CADDY_VERSION}..."
  if ! curl -fL -# --connect-timeout 15 --retry 2 -o "$tmp/caddy.tar.gz" "$url"; then
    rm -rf "$tmp"
    red "Caddy 下载失败，请检查 VPS 能否访问 GitHub"
    return 1
  fi
  sum=$(sha512sum "$tmp/caddy.tar.gz" | awk '{print $1}')
  if [[ -z "$sum" || "$sum" != "$(caddy_sha512 "$arch")" ]]; then
    rm -rf "$tmp"
    red "Caddy 文件校验失败 (SHA-512 与官方不一致)，没有安装"
    return 1
  fi
  # /tmp 可能禁止执行程序，复制到目标目录后再检查能否运行
  if tar -xzf "$tmp/caddy.tar.gz" -C "$tmp" caddy && cp "$tmp/caddy" "$1.tmp" && chown root:root "$1.tmp" && \
     chmod 755 "$1.tmp" && "$1.tmp" version >/dev/null 2>&1 && mv -f "$1.tmp" "$1"; then
    rm -rf "$tmp"
    return 0
  fi
  rm -rf "$tmp" "$1.tmp"
  red "Caddy 安装失败，请检查磁盘空间或系统架构"
  return 1
}

# 更新已安装的 Caddy；新版无法使用时换回原来的版本
update_caddy() {
  local bin=/usr/local/bin/caddy cur=$(installed_caddy_version) running=false
  if ! caddy_outdated; then
    green "Caddy 已是最新：v$cur"
    return 0
  fi
  caddy_running && running=true
  download_caddy "$bin.new" || return 1
  cp -p "$bin" "$bin.old" && mv -f "$bin.new" "$bin" || { rm -f "$bin.new" "$bin.old"; red "Caddy 更新失败，请检查磁盘空间"; return 1; }
  if { [[ ! -f /etc/caddy/Caddyfile ]] || check_caddyfile /etc/caddy/Caddyfile; } && { ! $running || restart_caddy; }; then
    rm -f "$bin.old"
    blue "Caddy 已从 v$cur 更新到 v$(installed_caddy_version)"
    return 0
  fi
  mv -f "$bin.old" "$bin"
  red "Caddy 更新失败，已换回 v$cur"
  $running && restart_caddy
  return 1
}

caddyservice() {
  [[ "$use_caddy" != "true" ]] && return 0
  
  if [[ ! -f /usr/local/bin/caddy ]]; then
    echo
    if ! download_caddy /usr/local/bin/caddy; then
      caddy_ok=false
      return 1
    fi
    blue "Caddy v$(installed_caddy_version) 安装成功"
  fi

  local config_ok=true
  write_caddyfile || config_ok=false

  if command -v apk >/dev/null 2>&1; then
    cat > /etc/init.d/caddy <<EOF
#!/sbin/openrc-run
name="Caddy"
description="Caddy web server"
command="/usr/local/bin/caddy"
command_args="run --environ --config /etc/caddy/Caddyfile --adapter caddyfile"
command_background=true
pidfile="/var/run/caddy.pid"

supervisor=supervise-daemon

depend() {
    need net
    after firewall
}
EOF
    chmod +x /etc/init.d/caddy
    rc-update add caddy default
  else
    cat > /etc/systemd/system/caddy.service <<EOF
[Unit]
Description=Caddy
Documentation=https://caddyserver.com/docs/
After=network.target network-online.target
Requires=network-online.target

[Service]
Type=exec
User=root
Group=root
ExecStart=/usr/local/bin/caddy run --environ --config /etc/caddy/Caddyfile --adapter caddyfile
TimeoutStopSec=5s
LimitNPROC=10000
LimitNOFILE=1048576
PrivateTmp=true
ProtectSystem=full

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
    systemctl enable caddy
  fi

  $config_ok && restart_caddy || return 1
  blue "Caddy 服务已启动！"
}

# --- Service Management (Systemd & OpenRC) ---
# supervise-daemon 负责崩溃重启；日志交给 syslog，由系统限制大小
write_sb_openrc() {
  cat > /etc/init.d/sing-box <<EOF
#!/sbin/openrc-run
description="sing-box service"
supervisor=supervise-daemon
command="$SBFOLDER/sing-box"
command_args="run -c $SBFOLDER/config.json -C $SBFOLDER/conf/"
respawn_delay=10
respawn_max=0
rc_ulimit="-n 1048576"
output_logger="logger -t sing-box"
error_logger="logger -t sing-box"
depend() {
  use net
  after firewall
}
EOF
  chmod +x /etc/init.d/sing-box
}

# 反复崩溃时 OpenRC 仍显示 started，因此还要确认 sing-box 进程存在
sb_openrc_status() {
  rc-service sing-box status >/dev/null 2>&1 && pgrep -f "$SBFOLDER/sing-box run " >/dev/null && echo started
}

write_argo_openrc() {
  cat > /etc/init.d/argo <<EOF
#!/sbin/openrc-run
description="argo service"
supervisor=supervise-daemon
command="$SBFOLDER/cloudflared"
command_args="tunnel --no-autoupdate --edge-ip-version auto --protocol http2 run --token $1"
respawn_delay=5
respawn_max=0
output_logger="logger -t argo"
error_logger="logger -t argo"
depend() {
  need net
}
EOF
  chmod 700 /etc/init.d/argo
}

# 打开脚本时调用：把 Alpine 上没有守护的旧服务换成新写法，原本停止的服务保持停止
sync_openrc_services() {
  command -v apk >/dev/null 2>&1 || return
  local name running token
  for name in sing-box argo; do
    [ -f "/etc/init.d/$name" ] || continue
    grep -q '^supervisor=supervise-daemon' "/etc/init.d/$name" && continue
    if [ "$name" = argo ]; then
      token=$(cat "$SBFOLDER/sbargotoken.log" 2>/dev/null)
      [ -n "$token" ] || continue
    fi
    running=""
    rc-service "$name" status >/dev/null 2>&1 && running=1
    # 必须用旧的服务文件停止，换掉之后就找不到旧进程了
    rc-service "$name" stop >/dev/null 2>&1
    if [ "$name" = argo ]; then
      write_argo_openrc "$token"
    else
      write_sb_openrc
    fi
    [ -n "$running" ] && rc-service "$name" start >/dev/null 2>&1
  done
}

sbservice() {
  if command -v apk >/dev/null 2>&1; then
    write_sb_openrc
    rc-update add sing-box default
    rc-service sing-box start
  else
    cat > /etc/systemd/system/sing-box.service <<EOF
[Unit]
After=network.target nss-lookup.target
[Service]
User=root
WorkingDirectory=/root
CapabilityBoundingSet=CAP_NET_ADMIN CAP_NET_BIND_SERVICE CAP_NET_RAW
AmbientCapabilities=CAP_NET_ADMIN CAP_NET_BIND_SERVICE CAP_NET_RAW
ExecStart=/var/Sing-Box-DuolaD/sing-box run -c /var/Sing-Box-DuolaD/config.json -C /var/Sing-Box-DuolaD/conf/
ExecReload=/bin/kill -HUP \$MAINPID
Restart=on-failure
RestartSec=10
LimitNOFILE=infinity
[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
    systemctl enable sing-box >/dev/null 2>&1
    systemctl start sing-box
    systemctl restart sing-box
  fi
}

# --- IP Management ---
ipuuid() {
  if command -v apk >/dev/null 2>&1; then
    status_cmd="sb_openrc_status"
    status_pattern="started"
  else
    status_cmd="systemctl is-active sing-box"
    status_pattern="active"
  fi
  if [[ -n $($status_cmd 2>/dev/null | grep -w "$status_pattern") && -f "$SBFOLDER/sb.json" ]]; then
    v4v6
    if [[ -n $v4 && -n $v6 ]]; then
      echo "$v4" > "$SBFOLDER/v4.log"
      echo "$v6" > "$SBFOLDER/v6.log"
      green "调整 IPv4/IPv6 配置输出"
      yellow "1: 刷新本地 IP，使用 IPv4 配置输出 (回车默认)"
      yellow "2: 刷新本地 IP，使用 IPv6 配置输出"
      yellow "3: 刷新本地 IP，使用双栈配置输出"
      readp "请选择【1-3】:" menu
      if [ -z "$menu" ] || [ "$menu" = "1" ]; then
        server_ip="$v4"
        server_ipcl="$v4"
      elif [ "$menu" = "2" ]; then
        server_ip="$v6"
        server_ipcl="$v6"
      else
        server_ip="dual"
        server_ipcl="dual"
      fi
    else
      yellow "VPS并不是双栈VPS，不支持IP配置输出的切换"
      serip=$(get_public_ipv4)
      [[ -z "$serip" ]] && serip=$(get_public_ipv6)
      serip=$(echo "$serip" | tr -d '[]')
      server_ip="$serip"
      server_ipcl="$serip"
    fi
    echo "$server_ip" > "$SBFOLDER/server_ip.log"
    echo "$server_ipcl" > "$SBFOLDER/server_ipcl.log"
  else
    red "Sing-box服务未运行" && exit
  fi
}

wgcfgo() {
  warpcheck
  if [[ ! $wgcfv4 =~ on|plus && ! $wgcfv6 =~ on|plus ]]; then
    ipuuid
  else
    systemctl stop wg-quick@wgcf >/dev/null 2>&1
    kill -15 $(pgrep warp-go) >/dev/null 2>&1 && sleep 2
    ipuuid
    systemctl start wg-quick@wgcf >/dev/null 2>&1
    systemctl restart warp-go >/dev/null 2>&1
    systemctl enable warp-go >/dev/null 2>&1
    systemctl start warp-go >/dev/null 2>&1
  fi
}

# --- Client Configurations Exporters ---

# Strip comments helper
strip_json_comments() {
  local file="$1"
  if [[ "$file" == *"/sb.json" ]]; then
    if [ -f "$SBFOLDER/config.json" ]; then
      local combined_json=$(cat "$SBFOLDER/config.json" | sed 's|^\s*//.*||g; s|[ \t]\+//.*||g')
      if [ -d "$SBFOLDER/conf" ]; then
        for f in "$SBFOLDER/conf"/*.json; do
          if [ -f "$f" ]; then
            local f_json=$(cat "$f" | sed 's|^\s*//.*||g; s|[ \t]\+//.*||g')
            combined_json=$(jq --argjson f_json "$f_json" '.inbounds += ($f_json.inbounds // [])' <<< "$combined_json" 2>/dev/null || echo "$combined_json")
          fi
        done
      fi
      echo "$combined_json" > "$SBFOLDER/sb.json"
      echo "$combined_json"
      return
    fi
  fi
  if [ -f "$file" ]; then
    sed 's|^\s*//.*||g; s|[ \t]\+//.*||g' "$file"
  else
    echo "{}"
  fi
}

# 内置 WARP 出口的检测接口：仅监听本机，供 sb-health 检测 sing-box 正在使用的那条 WARP 连接
WARP_HEALTH_CONF="$SBFOLDER/conf/warp-health.json"

# 是否有分流规则实际经过内置 WARP 出口 (占位域名 DuolaD 不算)
warp_out_in_use() {
  jq -e '
    any(.endpoints[]?; .tag == "warp-out" and .type == "wireguard")
    and any(.route.rules[]?; .outbound == "warp-out"
      and ([.domain_suffix, .domain, .rule_set, .geosite, .geoip, .ip_cidr] | flatten | any(. != null and . != "DuolaD")))
  ' <<< "$1" >/dev/null 2>&1
}

# 输出检测接口的配置；未使用 WARP 出口、内核不支持或用户已自行配置 clash_api 时不输出
warp_health_config() {
  warp_out_in_use "$1" || return
  jq -e '.experimental.clash_api != null' <<< "$1" >/dev/null 2>&1 && return
  "$SBFOLDER/sing-box" version 2>/dev/null | grep -q with_clash_api || return
  # 沿用原有端口与密钥，除非端口已分配给某个协议
  local port=$(jq -r '.experimental.clash_api.external_controller // empty' "$WARP_HEALTH_CONF" 2>/dev/null | sed 's/.*://')
  local secret=$(jq -r '.experimental.clash_api.secret // empty' "$WARP_HEALTH_CONF" 2>/dev/null)
  if [ -z "$port" ] || [ -z "$secret" ] || jq -e --argjson p "$port" 'any(.inbounds[]?; .listen_port == $p)' <<< "$1" >/dev/null 2>&1; then
    secret=$(openssl rand -hex 16)
    while true; do
      port=$(shuf -i 20000-32000 -n 1)
      ss -tnl 2>/dev/null | awk '{print $4}' | grep -q ":$port\$" && continue
      jq -e --argjson p "$port" 'any(.inbounds[]?; .listen_port == $p)' <<< "$1" >/dev/null 2>&1 || break
    done
  fi
  jq -n --arg addr "127.0.0.1:$port" --arg secret "$secret" \
    '{experimental: {clash_api: {external_controller: $addr, secret: $secret}}}'
}

# 旧版的 H2 入站只接受安装时的域名，换证书或伪装域名后链接会失效；连接仍由路径和 UUID (或密码) 验证，不需要再限制域名
migrate_h2_host() {
  local tag file changed=false
  for tag in vless-h2-tls-sb vmess-h2-tls-sb trojan-h2-tls-sb vless-h2-reality-sb; do
    file="$SBFOLDER/conf/${tag}.json"
    jq -e '.inbounds[0].transport.host != null' "$file" >/dev/null 2>&1 || continue
    jq 'del(.inbounds[0].transport.host)' "$file" > "$file.tmp" && cat "$file.tmp" > "$file" && changed=true
    rm -f "$file.tmp"
  done
  $changed || return 0
  strip_json_comments "$SBFOLDER/sb.json" >/dev/null
  restart_running_singbox
}

sync_configs_from_sb_json() {
  if [ -f "$SBFOLDER/sb.json" ]; then
    local clean_json=$(sed 's|^\s*//.*||g; s|[ \t]\+//.*||g' "$SBFOLDER/sb.json")
    if [[ -n "$clean_json" ]]; then
      mkdir -p "$SBFOLDER/conf"
      local warp_health_json=$(warp_health_config "$clean_json")
      rm -f "$SBFOLDER/conf"/*.json
      [ -n "$warp_health_json" ] && (umask 077; echo "$warp_health_json" > "$WARP_HEALTH_CONF")
      
      local num_inbounds=$(echo "$clean_json" | jq '.inbounds | length' 2>/dev/null)
      if [[ -n "$num_inbounds" && "$num_inbounds" -gt 0 ]]; then
        for ((i=0; i<num_inbounds; i++)); do
          local inb=$(echo "$clean_json" | jq ".inbounds[$i]" 2>/dev/null)
          local tag=$(echo "$inb" | jq -r '.tag // empty' 2>/dev/null)
          if [[ -n "$tag" ]]; then
            echo "{\"inbounds\": [$inb]}" > "$SBFOLDER/conf/${tag}.json"
          fi
        done
      fi
      
      local base_config=$(echo "$clean_json" | jq '.inbounds = []' 2>/dev/null)
      if [[ -n "$base_config" ]]; then
        echo "$base_config" > "$SBFOLDER/config.json"
        echo "$base_config" > "$SBFOLDER/config10.json"
        echo "$base_config" > "$SBFOLDER/config11.json"
      fi
    fi
  fi
}

# 按证书类型设置导出节点所需的变量 (SNI、证书指纹、各直连协议的地址)
load_cert_params() {
  link_cert_type="$1"
  ym=$(cat /var/Sing-Box-DuolaD/domain.log 2>/dev/null)
  ym="${ym#\*.}"  # 泛域名证书的节点使用主域名
  is_self_signed=false
  local addr addr_cl cert
  if [[ "$link_cert_type" == "self" ]]; then
    is_self_signed=true
    cert="$SBFOLDER/self_cert.pem"
    [[ -s "$cert" ]] || cert="$SBFOLDER/cert.pem"
    SHA256=$(openssl x509 -in "$cert" -outform DER 2>/dev/null | sha256sum | awk '{print $1}')
    tls_sni=$(get_self_domain)
    addr="$server_ip"
    addr_cl="$server_ipcl"
  elif [[ "$link_cert_type" == "domain" && -n "$ym" ]]; then
    tls_sni="$ym"
    addr="$ym"
    addr_cl="$ym"
  else
    tls_sni=$(get_server_ip)
    addr="$tls_sni"
    addr_cl=$(cat "$SBFOLDER/server_ipcl.log" 2>/dev/null)
    [[ -z "$addr_cl" || "$addr_cl" == "dual" ]] && addr_cl="$addr"
  fi
  hy2_name="$tls_sni"; sb_hy2_ip="$addr"; cl_hy2_ip="$addr_cl"
  tu5_name="$tls_sni"; sb_tu5_ip="$addr"; cl_tu5_ip="$addr_cl"
  an_name="$tls_sni"; sb_an_ip="$addr"; cl_an_ip="$addr_cl"
}

use_proto_cert() {
  load_cert_params "$(proto_cert_type "$1")"
}

# 分享链接中的 TLS 参数
link_tls_params() {
  local params="insecure=0&allowInsecure=0"
  [[ "$is_self_signed" == "true" ]] && params+="&pinnedPeerCertSha256=$SHA256"
  echo "$params"
}

result_vl_vm_hy_tu() {
  sync_cert_domain
  rm -rf "$SBFOLDER"/{vm_ws_argo.txt,vm_ws.txt,vm_ws_tls.txt}
  
  server_ip=$(cat "$SBFOLDER/server_ip.log" 2>/dev/null | tr -d '[]')
  server_ipcl=$(cat "$SBFOLDER/server_ipcl.log" 2>/dev/null | tr -d '[]')

  if [[ -f "$SBFOLDER/cfvmadd_local.txt" ]]; then
    vmadd_local=$(cat "$SBFOLDER/cfvmadd_local.txt" 2>/dev/null)
  else
    vmadd_local="$server_ipcl"
  fi

  if [[ -f "$SBFOLDER/cfvmadd_argo.txt" ]]; then
    vmadd_argo=$(cat "$SBFOLDER/cfvmadd_argo.txt" 2>/dev/null)
  else
    vmadd_argo="cloudflare-ech.com"
  fi
  
  local clean_json=$(strip_json_comments "$SBFOLDER/sb.json")
  
  query_inbound_port() {
    local tag="$1"
    echo "$clean_json" | jq -r ".inbounds[] | select(.tag == \"$tag\") | .listen_port // empty" 2>/dev/null | head -n 1
  }

  uuid_vl_re=$(echo "$clean_json" | jq -r '.inbounds[] | select(.tag == "vless-reality-sb") | .users[0].uuid // empty' 2>/dev/null | head -n 1)
  uuid_vl_ws=$(echo "$clean_json" | jq -r '.inbounds[] | select(.tag == "vless-ws-tls-sb") | .users[0].uuid // empty' 2>/dev/null | head -n 1)
  uuid_vl_hu=$(echo "$clean_json" | jq -r '.inbounds[] | select(.tag == "vless-hu-tls-sb") | .users[0].uuid // empty' 2>/dev/null | head -n 1)
  uuid_vm_ws=$(echo "$clean_json" | jq -r '.inbounds[] | select(.tag == "vmess-ws-sb") | .users[0].uuid // empty' 2>/dev/null | head -n 1)
  uuid_vm_ws_tls=$(echo "$clean_json" | jq -r '.inbounds[] | select(.tag == "vmess-ws-tls-sb") | .users[0].uuid // empty' 2>/dev/null | head -n 1)
  uuid_vm_hu_tls=$(echo "$clean_json" | jq -r '.inbounds[] | select(.tag == "vmess-hu-tls-sb") | .users[0].uuid // empty' 2>/dev/null | head -n 1)
  uuid_tr_tls=$(echo "$clean_json" | jq -r '.inbounds[] | select(.tag == "trojan-tls-sb") | .users[0].password // empty' 2>/dev/null | head -n 1)
  uuid_tr_ws_tls=$(echo "$clean_json" | jq -r '.inbounds[] | select(.tag == "trojan-ws-tls-sb") | .users[0].password // empty' 2>/dev/null | head -n 1)
  uuid_tr_hu_tls=$(echo "$clean_json" | jq -r '.inbounds[] | select(.tag == "trojan-hu-tls-sb") | .users[0].password // empty' 2>/dev/null | head -n 1)
  uuid_hy2=$(echo "$clean_json" | jq -r '.inbounds[] | select(.tag == "hy2-sb") | .users[0].password // empty' 2>/dev/null | head -n 1)
  uuid_tu=$(echo "$clean_json" | jq -r '.inbounds[] | select(.tag == "tuic5-sb") | .users[0].uuid // empty' 2>/dev/null | head -n 1)
  uuid_an=$(echo "$clean_json" | jq -r '.inbounds[] | select(.tag == "anytls-sb") | .users[0].password // empty' 2>/dev/null | head -n 1)
  uuid_vm_tcp=$(echo "$clean_json" | jq -r '.inbounds[] | select(.tag == "vmess-tcp-sb") | .users[0].uuid // empty' 2>/dev/null | head -n 1)
  uuid_vm_http=$(echo "$clean_json" | jq -r '.inbounds[] | select(.tag == "vmess-http-sb") | .users[0].uuid // empty' 2>/dev/null | head -n 1)
  uuid_vm_quic=$(echo "$clean_json" | jq -r '.inbounds[] | select(.tag == "vmess-quic-sb") | .users[0].uuid // empty' 2>/dev/null | head -n 1)
  uuid_vm_h2_tls=$(echo "$clean_json" | jq -r '.inbounds[] | select(.tag == "vmess-h2-tls-sb") | .users[0].uuid // empty' 2>/dev/null | head -n 1)
  uuid_vl_h2=$(echo "$clean_json" | jq -r '.inbounds[] | select(.tag == "vless-h2-tls-sb") | .users[0].uuid // empty' 2>/dev/null | head -n 1)
  uuid_tr_h2_tls=$(echo "$clean_json" | jq -r '.inbounds[] | select(.tag == "trojan-h2-tls-sb") | .users[0].password // empty' 2>/dev/null | head -n 1)
  uuid_vl_h2_re=$(echo "$clean_json" | jq -r '.inbounds[] | select(.tag == "vless-h2-reality-sb") | .users[0].uuid // empty' 2>/dev/null | head -n 1)

  # 路径和 TUIC 密码可以单独修改，不一定等于 UUID；epath_ 和 epass_ 是用于链接的 URL 编码
  local path_vars="vless-ws-tls-sb:vl_ws vless-hu-tls-sb:vl_hu vmess-ws-sb:vm_ws vmess-ws-tls-sb:vm_ws_tls vmess-hu-tls-sb:vm_hu_tls trojan-ws-tls-sb:tr_ws_tls trojan-hu-tls-sb:tr_hu_tls vmess-h2-tls-sb:vm_h2_tls vless-h2-tls-sb:vl_h2 trojan-h2-tls-sb:tr_h2_tls vless-h2-reality-sb:vl_h2_re"
  local item val
  for item in $path_vars; do
    val=$(jq -r --arg tag "${item%%:*}" '.inbounds[] | select(.tag == $tag) | .transport.path // empty' <<< "$clean_json" 2>/dev/null | head -n 1)
    val="${val#/}"
    printf -v "path_${item##*:}" '%s' "$val"
    printf -v "epath_${item##*:}" '%s' "$(jq -rn --arg p "/$val" '$p | @uri')"
  done
  pass_tu=$(jq -r '.inbounds[] | select(.tag == "tuic5-sb") | .users[0].password // empty' <<< "$clean_json" 2>/dev/null | head -n 1)
  epass_tu=$(jq -rn --arg p "$pass_tu" '$p | @uri')

  socks_username=$(echo "$clean_json" | jq -r '.inbounds[] | select(.tag == "socks-sb") | .users[0].username // empty' 2>/dev/null | head -n 1)
  socks_password=$(echo "$clean_json" | jq -r '.inbounds[] | select(.tag == "socks-sb") | .users[0].password // empty' 2>/dev/null | head -n 1)
  
  port_vl_re=$(query_inbound_port "vless-reality-sb")
  port_vl_ws_tls=$(query_inbound_port "vless-ws-tls-sb")
  port_vl_hu_tls=$(query_inbound_port "vless-hu-tls-sb")
  port_vm_ws=$(query_inbound_port "vmess-ws-sb")
  port_vm_ws_tls=$(query_inbound_port "vmess-ws-tls-sb")
  port_vm_hu_tls=$(query_inbound_port "vmess-hu-tls-sb")
  port_tr_tls=$(query_inbound_port "trojan-tls-sb")
  port_tr_ws_tls=$(query_inbound_port "trojan-ws-tls-sb")
  port_tr_hu_tls=$(query_inbound_port "trojan-hu-tls-sb")
  port_ss=$(query_inbound_port "shadowsocks-sb")
  port_hy2=$(query_inbound_port "hy2-sb")
  port_tu=$(query_inbound_port "tuic5-sb")
  port_an=$(query_inbound_port "anytls-sb")
  port_vm_tcp=$(query_inbound_port "vmess-tcp-sb")
  port_vm_http=$(query_inbound_port "vmess-http-sb")
  port_vm_quic=$(query_inbound_port "vmess-quic-sb")
  port_vm_h2_tls=$(query_inbound_port "vmess-h2-tls-sb")
  port_vl_h2_tls=$(query_inbound_port "vless-h2-tls-sb")
  port_tr_h2_tls=$(query_inbound_port "trojan-h2-tls-sb")
  port_vl_h2_re=$(query_inbound_port "vless-h2-reality-sb")
  port_socks=$(query_inbound_port "socks-sb")

  # Reality keys
  vl_name=$(echo "$clean_json" | jq -r '.inbounds[] | select(.tag == "vless-reality-sb" or .tag == "vless-h2-reality-sb") | .tls.server_name // empty' 2>/dev/null | head -n 1)
  public_key=$(cat "$SBFOLDER/public.key" 2>/dev/null)
  short_id=$(echo "$clean_json" | jq -r ' (.inbounds[] | select(.tag == "vless-reality-sb" or .tag == "vless-h2-reality-sb") | .tls.reality.short_id[0]) // empty' 2>/dev/null | head -n 1)
  
  # Shadowsocks credentials
  ss_password=$(echo "$clean_json" | jq -r '.inbounds[] | select(.tag == "shadowsocks-sb") | .password // empty' 2>/dev/null | head -n 1)
  ss_method=$(echo "$clean_json" | jq -r '.inbounds[] | select(.tag == "shadowsocks-sb") | .method // empty' 2>/dev/null | head -n 1)

  # Hysteria 2 parameters
  hy2_ports=$(iptables -t nat -nL --line 2>/dev/null | grep -w "$port_hy2" | awk '{print $8}' | sed 's/dpts://; s/dpt://' | tr '\n' ',' | sed 's/,$//')
  if [[ -n $hy2_ports ]]; then
    cmhy2pt=$(echo $hy2_ports | tr ':' '-')
    hyps="&mport=$cmhy2pt"
    sbhy2pt=$(echo "$port_hy2,$hy2_ports" | tr ',' '\n' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//' | grep -v '^$' | awk '!seen[$0]++' | jq -R . | jq -s -c .)
    hy2zfport="$hy2_ports"
  else
    hyps=""
    sbhy2pt=""
    hy2zfport="未添加"
  fi

  # TUIC parameters
  tu5_ports=$(iptables -t nat -nL --line 2>/dev/null | grep -w "$port_tu" | awk '{print $8}' | sed 's/dpts://; s/dpt://' | tr '\n' ',' | sed 's/,$//')
  if [[ -n $tu5_ports ]]; then
    tu5zfport="$tu5_ports"
  else
    tu5zfport="未添加"
  fi
  
  # 默认使用全局证书；导出各协议时再用 use_proto_cert 换成该协议实际使用的证书
  load_cert_params "$(default_cert_type)"
}

resvless() {
  [[ -z "$port_vl_re" && -z "$port_vl_ws_tls" && -z "$port_vl_hu_tls" ]] && return 0
  server_ip=$(cat "$SBFOLDER/server_ip.log" 2>/dev/null)
  local vl_tls_params
  
  # 端口只看协议的传输模式，不看 Caddy 此刻是否在运行，否则停止期间导出的链接会用错端口
  local caddy_active=false
  [[ -f /usr/local/bin/caddy ]] && caddy_active=true

  local p_vl_ws="$port_vl_ws_tls"
  local p_vl_hu="$port_vl_hu_tls"
  local s_ip_ws="$server_ip"
  local s_ip_hu="$server_ip"
  
  if $caddy_active; then
    [[ "$(get_proto_mode "vless-ws-tls-sb")" == "caddy" ]] && p_vl_ws="443"
    [[ "$(get_proto_mode "vless-hu-tls-sb")" == "caddy" ]] && p_vl_hu="443"
  fi

  local ip_tag="IPV4"
  if [[ "$server_ip" =~ : ]]; then ip_tag="IPV6"; fi

  if [[ -n "$port_vl_re" ]]; then
    local re_fp=$(get_reality_fp "vl_re")
    echo
    white "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~"
    if [[ "$server_ip" = "dual" ]]; then
      local v4_addr=$(cat "$SBFOLDER/v4.log" 2>/dev/null)
      local v6_addr=$(cat "$SBFOLDER/v6.log" 2>/dev/null)
      vl_link_v4="vless://$uuid_vl_re@$v4_addr:$port_vl_re?encryption=none&flow=xtls-rprx-vision&security=reality&sni=$vl_name&fp=$re_fp&pbk=$public_key&sid=$short_id&type=tcp&headerType=none#vl-reality-$hostname-IPV4"
      vl_link_v6="vless://$uuid_vl_re@[$v6_addr]:$port_vl_re?encryption=none&flow=xtls-rprx-vision&security=reality&sni=$vl_name&fp=$re_fp&pbk=$public_key&sid=$short_id&type=tcp&headerType=none#vl-reality-$hostname-IPV6"
      echo -e "$vl_link_v4\n$vl_link_v6" > "$SBFOLDER/vl_reality.txt"
      red "🚀【 vless-reality-vision-IPV4 】节点信息如下：" && sleep 1
      echo -e "${yellow}$vl_link_v4${plain}\n"
      print_qr "$vl_link_v4"
      red "🚀【 vless-reality-vision-IPV6 】节点信息如下：" && sleep 1
      echo -e "${yellow}$vl_link_v6${plain}\n"
      print_qr "$vl_link_v6"
    else
      vl_link="vless://$uuid_vl_re@$(format_uri_host "$server_ip"):$port_vl_re?encryption=none&flow=xtls-rprx-vision&security=reality&sni=$vl_name&fp=$re_fp&pbk=$public_key&sid=$short_id&type=tcp&headerType=none#vl-reality-$hostname-$ip_tag"
      echo "$vl_link" > "$SBFOLDER/vl_reality.txt"
      red "🚀【 vless-reality-vision-$ip_tag 】节点信息如下：" && sleep 2
      echo -e "${yellow}$vl_link${plain}\n"
      print_qr "$vl_link"
    fi
  fi

  if [[ -n "$port_vl_ws_tls" ]]; then
    use_proto_cert "vless-ws-tls-sb"
    vl_tls_params=$(link_tls_params)
    [[ "$link_cert_type" == "domain" ]] && $caddy_active && s_ip_ws="$tls_sni"
    echo
    white "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~"
    if [[ "$server_ip" = "dual" ]]; then
      local v4_addr=$(cat "$SBFOLDER/v4.log" 2>/dev/null)
      local v6_addr=$(cat "$SBFOLDER/v6.log" 2>/dev/null)
      local vl_ws_link_v4="vless://$uuid_vl_ws@$v4_addr:$p_vl_ws?encryption=none&security=tls&sni=$tls_sni&type=ws&path=${epath_vl_ws}&${vl_tls_params}#vl-ws-tls-$hostname-IPV4"
      local vl_ws_link_v6="vless://$uuid_vl_ws@[$v6_addr]:$p_vl_ws?encryption=none&security=tls&sni=$tls_sni&type=ws&path=${epath_vl_ws}&${vl_tls_params}#vl-ws-tls-$hostname-IPV6"
      echo -e "$vl_ws_link_v4\n$vl_ws_link_v6" > "$SBFOLDER/vl_ws_tls.txt"
      red "🚀【 vless-ws-tls-IPV4 】节点信息如下：" && sleep 1
      echo -e "${yellow}$vl_ws_link_v4${plain}\n"
      print_qr "$vl_ws_link_v4"
      red "🚀【 vless-ws-tls-IPV6 】节点信息如下：" && sleep 1
      echo -e "${yellow}$vl_ws_link_v6${plain}\n"
      print_qr "$vl_ws_link_v6"
    else
      local vl_ws_link="vless://$uuid_vl_ws@$(format_uri_host "$s_ip_ws"):$p_vl_ws?encryption=none&security=tls&sni=$tls_sni&type=ws&path=${epath_vl_ws}&${vl_tls_params}#vl-ws-tls-$hostname-$ip_tag"
      echo "$vl_ws_link" > "$SBFOLDER/vl_ws_tls.txt"
      red "🚀【 vless-ws-tls-$ip_tag 】节点信息如下：" && sleep 2
      echo -e "${yellow}$vl_ws_link${plain}\n"
      print_qr "$vl_ws_link"
    fi
  fi

  if [[ -n "$port_vl_hu_tls" ]]; then
    use_proto_cert "vless-hu-tls-sb"
    vl_tls_params=$(link_tls_params)
    [[ "$link_cert_type" == "domain" ]] && $caddy_active && s_ip_hu="$tls_sni"
    echo
    white "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~"
    if [[ "$server_ip" = "dual" ]]; then
      local v4_addr=$(cat "$SBFOLDER/v4.log" 2>/dev/null)
      local v6_addr=$(cat "$SBFOLDER/v6.log" 2>/dev/null)
      local vl_hu_link_v4="vless://$uuid_vl_hu@$v4_addr:$p_vl_hu?encryption=none&security=tls&sni=$tls_sni&type=httpupgrade&path=${epath_vl_hu}&${vl_tls_params}#vl-hu-tls-$hostname-IPV4"
      local vl_hu_link_v6="vless://$uuid_vl_hu@[$v6_addr]:$p_vl_hu?encryption=none&security=tls&sni=$tls_sni&type=httpupgrade&path=${epath_vl_hu}&${vl_tls_params}#vl-hu-tls-$hostname-IPV6"
      echo -e "$vl_hu_link_v4\n$vl_hu_link_v6" > "$SBFOLDER/vl_hu_tls.txt"
      red "🚀【 vless-hu-tls-IPV4 】节点信息如下：" && sleep 1
      echo -e "${yellow}$vl_hu_link_v4${plain}\n"
      print_qr "$vl_hu_link_v4"
      red "🚀【 vless-hu-tls-IPV6 】节点信息如下：" && sleep 1
      echo -e "${yellow}$vl_hu_link_v6${plain}\n"
      print_qr "$vl_hu_link_v6"
    else
      local vl_hu_link="vless://$uuid_vl_hu@$(format_uri_host "$s_ip_hu"):$p_vl_hu?encryption=none&security=tls&sni=$tls_sni&type=httpupgrade&path=${epath_vl_hu}&${vl_tls_params}#vl-hu-tls-$hostname-$ip_tag"
      echo "$vl_hu_link" > "$SBFOLDER/vl_hu_tls.txt"
      red "🚀【 vless-hu-tls-$ip_tag 】节点信息如下：" && sleep 2
      echo -e "${yellow}$vl_hu_link${plain}\n"
      print_qr "$vl_hu_link"
    fi
  fi
}

resvmess() {
  [[ -z "$port_vm_ws" && -z "$port_vm_ws_tls" && -z "$port_vm_hu_tls" ]] && return 0
  server_ip=$(cat "$SBFOLDER/server_ip.log" 2>/dev/null)
  
  local caddy_active=false
  [[ -f /usr/local/bin/caddy ]] && caddy_active=true

  local p_vm_ws_tls="$port_vm_ws_tls"
  local p_vm_hu_tls="$port_vm_hu_tls"
  local s_ipcl_ws="$server_ipcl"
  local s_ipcl_hu="$server_ipcl"
  
  if $caddy_active; then
    [[ "$(get_proto_mode "vmess-ws-tls-sb")" == "caddy" ]] && p_vm_ws_tls="443"
    [[ "$(get_proto_mode "vmess-hu-tls-sb")" == "caddy" ]] && p_vm_hu_tls="443"
  fi

  local ip_tag="IPV4"
  if [[ "$server_ip" =~ : ]]; then ip_tag="IPV6"; fi

  if [[ -n "$port_vm_ws" ]]; then
    local port_active=false
    if [[ -f "$SBFOLDER/argo.log" && -s "$SBFOLDER/argo.log" ]] && \
       ps -ef | grep -v grep | grep -q "cloudflared.*localhost:$port_vm_ws"; then
      port_active=true
    fi
    
    if $port_active; then
      echo
      white "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~"
      red "🚀【 vmess-ws(tls)+Argo-$ip_tag 】临时节点信息如下 (可选择3-8-3，自定义CDN优选地址)：" && sleep 2
      echo
      echo "分享链接【v2rayn、v2rayng、nekobox、小火箭shadowrocket】"
      local argo_domain=$(argo_temp_domain)
      local vm_argo_temp_link="vmess://$(echo '{"add":"'$vmadd_argo'","aid":"0","host":"'$argo_domain'","id":"'$uuid_vm_ws'","net":"ws","path":"'$path_vm_ws'","port":"443","ps":"'vm-argo-$hostname-$ip_tag'","tls":"tls","sni":"'$argo_domain'","fp":"chrome","type":"none","v":"2"}' | base64 -w 0)"
      echo -e "${yellow}$vm_argo_temp_link${plain}"
      echo
      echo "$vm_argo_temp_link" > "$SBFOLDER/vm_ws_argols.txt"
      print_qr "$vm_argo_temp_link"
    fi
    
    local fixed_argo_active=false
    if [[ -f "$SBFOLDER/sbargoym.log" && -s "$SBFOLDER/sbargoym.log" ]] && \
       { systemctl is-active --quiet argo 2>/dev/null || rc-service argo status 2>/dev/null | grep -q "started"; }; then
      fixed_argo_active=true
    fi
    
    if $fixed_argo_active; then
      local argogd=$(cat "$SBFOLDER/sbargoym.log" 2>/dev/null)
      echo
      white "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~"
      red "🚀【 vmess-ws(tls)+Argo-$ip_tag 】固定节点信息如下 (可选择3-8-3，自定义CDN优选地址)：" && sleep 2
      echo
      echo "分享链接【v2rayn、v2rayng、nekobox、小火箭shadowrocket】"
      local vm_argo_fixed_link="vmess://$(echo '{"add":"'$vmadd_argo'","aid":"0","host":"'$argogd'","id":"'$uuid_vm_ws'","net":"ws","path":"'$path_vm_ws'","port":"443","ps":"'vm-argo-$hostname-$ip_tag'","tls":"tls","sni":"'$argogd'","fp":"chrome","type":"none","v":"2"}' | base64 -w 0)"
      echo -e "${yellow}$vm_argo_fixed_link${plain}"
      echo
      echo "$vm_argo_fixed_link" > "$SBFOLDER/vm_ws_argogd.txt"
      print_qr "$vm_argo_fixed_link"
    fi
    
    echo
    white "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~"
    if [[ -f "$SBFOLDER/cfvmadd_local.txt" ]]; then
      local vm_ws_link="vmess://$(echo '{"add":"'$vmadd_local'","aid":"0","host":"'$tls_sni'","id":"'$uuid_vm_ws'","net":"ws","path":"'$path_vm_ws'","port":"'$port_vm_ws'","ps":"'vm-ws-$hostname-$ip_tag'","tls":"","type":"none","v":"2"}' | base64 -w 0)"
      echo "$vm_ws_link" > "$SBFOLDER/vm_ws.txt"
      red "🚀【 vmess-ws-$ip_tag 】节点信息如下 (已启用自定义优选地址)：" && sleep 2
      echo -e "${yellow}$vm_ws_link${plain}\n"
      print_qr "$vm_ws_link"
    elif [[ "$server_ip" = "dual" ]]; then
      local v4_addr=$(cat "$SBFOLDER/v4.log" 2>/dev/null)
      local v6_addr=$(cat "$SBFOLDER/v6.log" 2>/dev/null)
      local vm_ws_link_v4="vmess://$(echo '{"add":"'$v4_addr'","aid":"0","host":"'$tls_sni'","id":"'$uuid_vm_ws'","net":"ws","path":"'$path_vm_ws'","port":"'$port_vm_ws'","ps":"'vm-ws-$hostname-IPV4'","tls":"","type":"none","v":"2"}' | base64 -w 0)"
      local vm_ws_link_v6="vmess://$(echo '{"add":"['$v6_addr']","aid":"0","host":"'$tls_sni'","id":"'$uuid_vm_ws'","net":"ws","path":"'$path_vm_ws'","port":"'$port_vm_ws'","ps":"'vm-ws-$hostname-IPV6'","tls":"","type":"none","v":"2"}' | base64 -w 0)"
      echo -e "$vm_ws_link_v4\n$vm_ws_link_v6" > "$SBFOLDER/vm_ws.txt"
      red "🚀【 vmess-ws-IPV4 】节点信息如下 (建议选择3-8-1，设置为CDN优选节点)：" && sleep 1
      echo -e "${yellow}$vm_ws_link_v4${plain}\n"
      print_qr "$vm_ws_link_v4"
      red "🚀【 vmess-ws-IPV6 】节点信息如下 (建议选择3-8-1，设置为CDN优选节点)：" && sleep 1
      echo -e "${yellow}$vm_ws_link_v6${plain}\n"
      print_qr "$vm_ws_link_v6"
    else
      local vm_ws_link="vmess://$(echo '{"add":"'$server_ipcl'","aid":"0","host":"'$tls_sni'","id":"'$uuid_vm_ws'","net":"ws","path":"'$path_vm_ws'","port":"'$port_vm_ws'","ps":"'vm-ws-$hostname-$ip_tag'","tls":"","type":"none","v":"2"}' | base64 -w 0)"
      echo "$vm_ws_link" > "$SBFOLDER/vm_ws.txt"
      red "🚀【 vmess-ws-$ip_tag 】节点信息如下 (建议选择3-8-1，设置为CDN优选节点)：" && sleep 2
      echo -e "${yellow}$vm_ws_link${plain}\n"
      print_qr "$vm_ws_link"
    fi
  fi

  if [[ -n "$port_vm_ws_tls" ]]; then
    use_proto_cert "vmess-ws-tls-sb"
    [[ "$link_cert_type" == "domain" ]] && $caddy_active && s_ipcl_ws="$tls_sni"
    echo
    white "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~"
    if [[ -f "$SBFOLDER/cfvmadd_local.txt" ]]; then
      red "🚀【 vmess-ws-tls-$ip_tag 】节点信息如下 (已启用自定义优选地址)：" && sleep 2
      local vm_ws_tls_link="vmess://$(echo '{"add":"'$vmadd_local'","aid":"0","host":"'$tls_sni'","id":"'$uuid_vm_ws_tls'","net":"ws","path":"'$path_vm_ws_tls'","port":"'$p_vm_ws_tls'","ps":"'vm-ws-tls-$hostname-$ip_tag'","tls":"tls","sni":"'$tls_sni'","fp":"chrome","type":"none","v":"2"}' | base64 -w 0)"
      echo -e "${yellow}$vm_ws_tls_link${plain}"
      print_qr "$vm_ws_tls_link"
      echo "$vm_ws_tls_link" > "$SBFOLDER/vm_ws_tls.txt"
    elif [[ "$server_ip" = "dual" ]]; then
      local v4_addr=$(cat "$SBFOLDER/v4.log" 2>/dev/null)
      local v6_addr=$(cat "$SBFOLDER/v6.log" 2>/dev/null)
      local vm_ws_tls_link_v4="vmess://$(echo '{"add":"'$v4_addr'","aid":"0","host":"'$tls_sni'","id":"'$uuid_vm_ws_tls'","net":"ws","path":"'$path_vm_ws_tls'","port":"'$p_vm_ws_tls'","ps":"'vm-ws-tls-$hostname-IPV4'","tls":"tls","sni":"'$tls_sni'","fp":"chrome","type":"none","v":"2"}' | base64 -w 0)"
      local vm_ws_tls_link_v6="vmess://$(echo '{"add":"['$v6_addr']","aid":"0","host":"'$tls_sni'","id":"'$uuid_vm_ws_tls'","net":"ws","path":"'$path_vm_ws_tls'","port":"'$p_vm_ws_tls'","ps":"'vm-ws-tls-$hostname-IPV6'","tls":"tls","sni":"'$tls_sni'","fp":"chrome","type":"none","v":"2"}' | base64 -w 0)"
      echo -e "$vm_ws_tls_link_v4\n$vm_ws_tls_link_v6" > "$SBFOLDER/vm_ws_tls.txt"
      red "🚀【 vmess-ws-tls-IPV4 】节点信息如下 (建议选择3-8-1，设置为CDN优选节点)：" && sleep 1
      echo -e "${yellow}$vm_ws_tls_link_v4${plain}\n"
      print_qr "$vm_ws_tls_link_v4"
      red "🚀【 vmess-ws-tls-IPV6 】节点信息如下 (建议选择3-8-1，设置为CDN优选节点)：" && sleep 1
      echo -e "${yellow}$vm_ws_tls_link_v6${plain}\n"
      print_qr "$vm_ws_tls_link_v6"
    else
      red "🚀【 vmess-ws-tls-$ip_tag 】节点信息如下 (建议选择3-8-1，设置为CDN优选节点)：" && sleep 2
      local vm_ws_tls_link="vmess://$(echo '{"add":"'$s_ipcl_ws'","aid":"0","host":"'$tls_sni'","id":"'$uuid_vm_ws_tls'","net":"ws","path":"'$path_vm_ws_tls'","port":"'$p_vm_ws_tls'","ps":"'vm-ws-tls-$hostname-$ip_tag'","tls":"tls","sni":"'$tls_sni'","fp":"chrome","type":"none","v":"2"}' | base64 -w 0)"
      echo -e "${yellow}$vm_ws_tls_link${plain}"
      print_qr "$vm_ws_tls_link"
      echo "$vm_ws_tls_link" > "$SBFOLDER/vm_ws_tls.txt"
    fi
  fi

  if [[ -n "$port_vm_hu_tls" ]]; then
    use_proto_cert "vmess-hu-tls-sb"
    [[ "$link_cert_type" == "domain" ]] && $caddy_active && s_ipcl_hu="$tls_sni"
    echo
    white "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~"
    if [[ "$server_ip" = "dual" ]]; then
      local v4_addr=$(cat "$SBFOLDER/v4.log" 2>/dev/null)
      local v6_addr=$(cat "$SBFOLDER/v6.log" 2>/dev/null)
      local vm_hu_tls_link_v4="vmess://$(echo '{"add":"'$v4_addr'","aid":"0","host":"'$tls_sni'","id":"'$uuid_vm_hu_tls'","net":"httpupgrade","path":"'$path_vm_hu_tls'","port":"'$p_vm_hu_tls'","ps":"'vm-hu-tls-$hostname-IPV4'","tls":"tls","sni":"'$tls_sni'","fp":"chrome","type":"none","v":"2"}' | base64 -w 0)"
      local vm_hu_tls_link_v6="vmess://$(echo '{"add":"['$v6_addr']","aid":"0","host":"'$tls_sni'","id":"'$uuid_vm_hu_tls'","net":"httpupgrade","path":"'$path_vm_hu_tls'","port":"'$p_vm_hu_tls'","ps":"'vm-hu-tls-$hostname-IPV6'","tls":"tls","sni":"'$tls_sni'","fp":"chrome","type":"none","v":"2"}' | base64 -w 0)"
      echo -e "$vm_hu_tls_link_v4\n$vm_hu_tls_link_v6" > "$SBFOLDER/vm_hu_tls.txt"
      red "🚀【 vmess-hu-tls-IPV4 】节点信息如下 (建议选择3-8-1，设置为CDN优选节点)：" && sleep 1
      echo -e "${yellow}$vm_hu_tls_link_v4${plain}\n"
      print_qr "$vm_hu_tls_link_v4"
      red "🚀【 vmess-hu-tls-IPV6 】节点信息如下 (建议选择3-8-1，设置为CDN优选节点)：" && sleep 1
      echo -e "${yellow}$vm_hu_tls_link_v6${plain}\n"
      print_qr "$vm_hu_tls_link_v6"
    else
      local vm_hu_tls_link="vmess://$(echo '{"add":"'$s_ipcl_hu'","aid":"0","host":"'$tls_sni'","id":"'$uuid_vm_hu_tls'","net":"httpupgrade","path":"'$path_vm_hu_tls'","port":"'$p_vm_hu_tls'","ps":"'vm-hu-tls-$hostname-$ip_tag'","tls":"tls","sni":"'$tls_sni'","fp":"chrome","type":"none","v":"2"}' | base64 -w 0)"
      echo "$vm_hu_tls_link" > "$SBFOLDER/vm_hu_tls.txt"
      red "🚀【 vmess-hu-tls-$ip_tag 】节点信息如下 (建议选择3-8-1，设置为CDN优选节点)：" && sleep 2
      echo -e "${yellow}$vm_hu_tls_link${plain}\n"
      print_qr "$vm_hu_tls_link"
    fi
  fi
}

reshy2() {
  [[ -z "$port_hy2" ]] && return 0
  use_proto_cert "hy2-sb"
  echo
  white "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~"
  local hy2_params="insecure=0&alpn=h3"
  if [[ "$is_self_signed" = "true" ]]; then
    hy2_params="insecure=0&sni=$(get_self_domain)&pinnedPeerCertSha256=$SHA256&alpn=h3"
  else
    hy2_params="sni=$hy2_name&insecure=0&alpn=h3"
  fi
  server_ip=$(cat "$SBFOLDER/server_ip.log" 2>/dev/null)
  local ip_tag="IPV4"
  if [[ "$server_ip" =~ : ]]; then ip_tag="IPV6"; fi

  if [[ "$server_ip" = "dual" ]]; then
    local v4_addr=$(cat "$SBFOLDER/v4.log" 2>/dev/null)
    local v6_addr=$(cat "$SBFOLDER/v6.log" 2>/dev/null)
    hy2_link_v4="hysteria2://$uuid_hy2@$v4_addr:$port_hy2?$hy2_params$hyps#hy2-$hostname-IPV4"
    hy2_link_v6="hysteria2://$uuid_hy2@[$v6_addr]:$port_hy2?$hy2_params$hyps#hy2-$hostname-IPV6"
    echo -e "$hy2_link_v4\n$hy2_link_v6" > "$SBFOLDER/hy2.txt"
    red "🚀【 Hysteria-2-IPV4 】节点信息如下：" && sleep 1
    echo -e "${yellow}$hy2_link_v4${plain}\n"
    print_qr "$hy2_link_v4"
    red "🚀【 Hysteria-2-IPV6 】节点信息如下：" && sleep 1
    echo -e "${yellow}$hy2_link_v6${plain}\n"
    print_qr "$hy2_link_v6"
  else
    hy2_link="hysteria2://$uuid_hy2@$(format_uri_host "$sb_hy2_ip"):$port_hy2?$hy2_params$hyps#hy2-$hostname-$ip_tag"
    echo "$hy2_link" > "$SBFOLDER/hy2.txt"
    red "🚀【 Hysteria-2-$ip_tag 】节点信息如下：" && sleep 2
    echo -e "${yellow}$hy2_link${plain}\n"
    print_qr "$hy2_link"
  fi
}

restu5() {
  [[ -z "$port_tu" ]] && return 0
  use_proto_cert "tuic5-sb"
  echo
  white "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~"
  local tu5_params="insecure=0&allowInsecure=0&allow_insecure=0&alpn=h3"
  if [[ "$is_self_signed" = "true" ]]; then
    tu5_params="sni=$(get_self_domain)&insecure=0&allowInsecure=0&allow_insecure=0&pinnedPeerCertSha256=$SHA256&alpn=h3"
  else
    tu5_params="sni=$tu5_name&insecure=0&allowInsecure=0&allow_insecure=0&alpn=h3"
  fi
  server_ip=$(cat "$SBFOLDER/server_ip.log" 2>/dev/null | tr -d '[]')
  local ip_tag="IPV4"
  if [[ "$server_ip" =~ : ]]; then ip_tag="IPV6"; fi

  if [[ "$server_ip" = "dual" ]]; then
    local v4_addr=$(cat "$SBFOLDER/v4.log" 2>/dev/null)
    local v6_addr=$(cat "$SBFOLDER/v6.log" 2>/dev/null)
    tu_link_v4="tuic://$uuid_tu:$epass_tu@$v4_addr:$port_tu?$tu5_params#tuic5-$hostname-IPV4"
    tu_link_v6="tuic://$uuid_tu:$epass_tu@[$v6_addr]:$port_tu?$tu5_params#tuic5-$hostname-IPV6"
    echo -e "$tu_link_v4\n$tu_link_v6" > "$SBFOLDER/tuic5.txt"
    red "🚀【 Tuic-v5-IPV4 】节点信息如下：" && sleep 1
    echo -e "${yellow}$tu_link_v4${plain}\n"
    print_qr "$tu_link_v4"
    red "🚀【 Tuic-v5-IPV6 】节点信息如下：" && sleep 1
    echo -e "${yellow}$tu_link_v6${plain}\n"
    print_qr "$tu_link_v6"
  else
    tu_link="tuic://$uuid_tu:$epass_tu@$(format_uri_host "$sb_tu5_ip"):$port_tu?$tu5_params#tuic5-$hostname-$ip_tag"
    echo "$tu_link" > "$SBFOLDER/tuic5.txt"
    red "🚀【 Tuic-v5-$ip_tag 】节点信息如下：" && sleep 2
    echo -e "${yellow}$tu_link${plain}\n"
    print_qr "$tu_link"
  fi
}

resan() {
  [[ -z "$port_an" ]] && return 0
  use_proto_cert "anytls-sb"
  echo
  white "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~"
  local an_params="sni=$an_name&allowInsecure=0&insecure=0"
  if [[ "$is_self_signed" = "true" ]]; then
    an_params="sni=$(get_self_domain)&allowInsecure=0&insecure=0&pinnedPeerCertSha256=$SHA256"
  fi
  server_ip=$(cat "$SBFOLDER/server_ip.log" 2>/dev/null | tr -d '[]')
  local ip_tag="IPV4"
  if [[ "$server_ip" =~ : ]]; then ip_tag="IPV6"; fi

  if [[ "$server_ip" = "dual" ]]; then
    local v4_addr=$(cat "$SBFOLDER/v4.log" 2>/dev/null)
    local v6_addr=$(cat "$SBFOLDER/v6.log" 2>/dev/null)
    an_link_v4="anytls://$uuid_an@$v4_addr:$port_an?$an_params#anytls-$hostname-IPV4"
    an_link_v6="anytls://$uuid_an@[${v6_addr}]:$port_an?$an_params#anytls-$hostname-IPV6"
    echo -e "$an_link_v4\n$an_link_v6" > "$SBFOLDER/an.txt"
    red "🚀【 Anytls-IPV4 】节点信息如下：" && sleep 1
    echo -e "${yellow}$an_link_v4${plain}\n"
    print_qr "$an_link_v4"
    red "🚀【 Anytls-IPV6 】节点信息如下：" && sleep 1
    echo -e "${yellow}$an_link_v6${plain}\n"
    print_qr "$an_link_v6"
  else
    an_link="anytls://$uuid_an@$(format_uri_host "$sb_an_ip"):$port_an?$an_params#anytls-$hostname-$ip_tag"
    echo "$an_link" > "$SBFOLDER/an.txt"
    red "🚀【 Anytls-$ip_tag 】节点信息如下：" && sleep 2
    echo -e "${yellow}$an_link${plain}\n"
    print_qr "$an_link"
  fi
}

restrojan() {
  [[ -z "$port_tr_tls" && -z "$port_tr_ws_tls" && -z "$port_tr_hu_tls" ]] && return 0
  server_ip=$(cat "$SBFOLDER/server_ip.log" 2>/dev/null)
  local tr_tls_params
  
  local caddy_active=false
  [[ -f /usr/local/bin/caddy ]] && caddy_active=true

  local p_tr_ws_tls="$port_tr_ws_tls"
  local p_tr_hu_tls="$port_tr_hu_tls"
  local s_ip_ws="$server_ip"
  local s_ip_hu="$server_ip"
  
  if $caddy_active; then
    [[ "$(get_proto_mode "trojan-ws-tls-sb")" == "caddy" ]] && p_tr_ws_tls="443"
    [[ "$(get_proto_mode "trojan-hu-tls-sb")" == "caddy" ]] && p_tr_hu_tls="443"
  fi

  local ip_tag="IPV4"
  if [[ "$server_ip" =~ : ]]; then ip_tag="IPV6"; fi

  if [[ -n "$port_tr_tls" ]]; then
    use_proto_cert "trojan-tls-sb"
    tr_tls_params=$(link_tls_params)
    echo
    white "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~"
    if [[ "$server_ip" = "dual" ]]; then
      local v4_addr=$(cat "$SBFOLDER/v4.log" 2>/dev/null)
      local v6_addr=$(cat "$SBFOLDER/v6.log" 2>/dev/null)
      local tr_link_v4="trojan://$uuid_tr_tls@$v4_addr:$port_tr_tls?security=tls&sni=$tls_sni&${tr_tls_params}#tr-tls-$hostname-IPV4"
      local tr_link_v6="trojan://$uuid_tr_tls@[$v6_addr]:$port_tr_tls?security=tls&sni=$tls_sni&${tr_tls_params}#tr-tls-$hostname-IPV6"
      echo -e "$tr_link_v4\n$tr_link_v6" > "$SBFOLDER/tr_tls.txt"
      red "🚀【 Trojan-TLS-IPV4 】节点信息如下：" && sleep 1
      echo -e "${yellow}$tr_link_v4${plain}\n"
      print_qr "$tr_link_v4"
      red "🚀【 Trojan-TLS-IPV6 】节点信息如下：" && sleep 1
      echo -e "${yellow}$tr_link_v6${plain}\n"
      print_qr "$tr_link_v6"
    else
      local tr_link="trojan://$uuid_tr_tls@$(format_uri_host "$server_ip"):$port_tr_tls?security=tls&sni=$tls_sni&${tr_tls_params}#tr-tls-$hostname-$ip_tag"
      echo "$tr_link" > "$SBFOLDER/tr_tls.txt"
      red "🚀【 Trojan-TLS-$ip_tag 】节点信息如下：" && sleep 2
      echo -e "${yellow}$tr_link${plain}\n"
      print_qr "$tr_link"
    fi
  fi

  if [[ -n "$port_tr_ws_tls" ]]; then
    use_proto_cert "trojan-ws-tls-sb"
    tr_tls_params=$(link_tls_params)
    [[ "$link_cert_type" == "domain" ]] && $caddy_active && s_ip_ws="$tls_sni"
    echo
    white "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~"
    if [[ "$server_ip" = "dual" ]]; then
      local v4_addr=$(cat "$SBFOLDER/v4.log" 2>/dev/null)
      local v6_addr=$(cat "$SBFOLDER/v6.log" 2>/dev/null)
      local tr_ws_link_v4="trojan://$uuid_tr_ws_tls@$v4_addr:$p_tr_ws_tls?security=tls&sni=$tls_sni&type=ws&path=${epath_tr_ws_tls}&${tr_tls_params}#tr-ws-tls-$hostname-IPV4"
      local tr_ws_link_v6="trojan://$uuid_tr_ws_tls@[$v6_addr]:$p_tr_ws_tls?security=tls&sni=$tls_sni&type=ws&path=${epath_tr_ws_tls}&${tr_tls_params}#tr-ws-tls-$hostname-IPV6"
      echo -e "$tr_ws_link_v4\n$tr_ws_link_v6" > "$SBFOLDER/tr_ws_tls.txt"
      red "🚀【 Trojan-WS-TLS-IPV4 】节点信息如下：" && sleep 1
      echo -e "${yellow}$tr_ws_link_v4${plain}\n"
      print_qr "$tr_ws_link_v4"
      red "🚀【 Trojan-WS-TLS-IPV6 】节点信息如下：" && sleep 1
      echo -e "${yellow}$tr_ws_link_v6${plain}\n"
      print_qr "$tr_ws_link_v6"
    else
      local tr_ws_link="trojan://$uuid_tr_ws_tls@$(format_uri_host "$s_ip_ws"):$p_tr_ws_tls?security=tls&sni=$tls_sni&type=ws&path=${epath_tr_ws_tls}&${tr_tls_params}#tr-ws-tls-$hostname-$ip_tag"
      echo "$tr_ws_link" > "$SBFOLDER/tr_ws_tls.txt"
      red "🚀【 Trojan-WS-TLS-$ip_tag 】节点信息如下：" && sleep 2
      echo -e "${yellow}$tr_ws_link${plain}\n"
      print_qr "$tr_ws_link"
    fi
  fi

  if [[ -n "$port_tr_hu_tls" ]]; then
    use_proto_cert "trojan-hu-tls-sb"
    tr_tls_params=$(link_tls_params)
    [[ "$link_cert_type" == "domain" ]] && $caddy_active && s_ip_hu="$tls_sni"
    echo
    white "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~"
    if [[ "$server_ip" = "dual" ]]; then
      local v4_addr=$(cat "$SBFOLDER/v4.log" 2>/dev/null)
      local v6_addr=$(cat "$SBFOLDER/v6.log" 2>/dev/null)
      local tr_hu_link_v4="trojan://$uuid_tr_hu_tls@$v4_addr:$p_tr_hu_tls?security=tls&sni=$tls_sni&type=httpupgrade&path=${epath_tr_hu_tls}&${tr_tls_params}#tr-hu-tls-$hostname-IPV4"
      local tr_hu_link_v6="trojan://$uuid_tr_hu_tls@[$v6_addr]:$p_tr_hu_tls?security=tls&sni=$tls_sni&type=httpupgrade&path=${epath_tr_hu_tls}&${tr_tls_params}#tr-hu-tls-$hostname-IPV6"
      echo -e "$tr_hu_link_v4\n$tr_hu_link_v6" > "$SBFOLDER/tr_hu_tls.txt"
      red "🚀【 Trojan-HTTPUpgrade-TLS-IPV4 】节点信息如下：" && sleep 1
      echo -e "${yellow}$tr_hu_link_v4${plain}\n"
      print_qr "$tr_hu_link_v4"
      red "🚀【 Trojan-HTTPUpgrade-TLS-IPV6 】节点信息如下：" && sleep 1
      echo -e "${yellow}$tr_hu_link_v6${plain}\n"
      print_qr "$tr_hu_link_v6"
    else
      local tr_hu_link="trojan://$uuid_tr_hu_tls@$(format_uri_host "$s_ip_hu"):$p_tr_hu_tls?security=tls&sni=$tls_sni&type=httpupgrade&path=${epath_tr_hu_tls}&${tr_tls_params}#tr-hu-tls-$hostname-$ip_tag"
      echo "$tr_hu_link" > "$SBFOLDER/tr_hu_tls.txt"
      red "🚀【 Trojan-HTTPUpgrade-TLS-$ip_tag 】节点信息如下：" && sleep 2
      echo -e "${yellow}$tr_hu_link${plain}\n"
      print_qr "$tr_hu_link"
    fi
  fi
}

resshadowsocks() {
  [[ -z "$port_ss" ]] && return 0
  echo
  white "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~"
  server_ip=$(cat "$SBFOLDER/server_ip.log" 2>/dev/null | tr -d '[]')
  local b64_cred=$(echo -n "${ss_method:-2022-blake3-aes-128-gcm}:$ss_password" | base64 -w 0)
  local ip_tag="IPV4"
  if [[ "$server_ip" =~ : ]]; then ip_tag="IPV6"; fi
  
  if [[ "$server_ip" = "dual" ]]; then
    local v4_addr=$(cat "$SBFOLDER/v4.log" 2>/dev/null)
    local v6_addr=$(cat "$SBFOLDER/v6.log" 2>/dev/null)
    local ss_link_v4="ss://$b64_cred@$v4_addr:$port_ss#ss-$hostname-IPV4"
    local ss_link_v6="ss://$b64_cred@[$v6_addr]:$port_ss#ss-$hostname-IPV6"
    echo -e "$ss_link_v4\n$ss_link_v6" > "$SBFOLDER/ss.txt"
    red "🚀【 Shadowsocks-IPV4 】节点信息如下：" && sleep 1
    echo -e "${yellow}$ss_link_v4${plain}\n"
    print_qr "$ss_link_v4"
    red "🚀【 Shadowsocks-IPV6 】节点信息如下：" && sleep 1
    echo -e "${yellow}$ss_link_v6${plain}\n"
    print_qr "$ss_link_v6"
  else
    local ss_link="ss://$b64_cred@$(format_uri_host "$server_ip"):$port_ss#ss-$hostname-$ip_tag"
    echo "$ss_link" > "$SBFOLDER/ss.txt"
    red "🚀【 Shadowsocks-$ip_tag 】节点信息如下：" && sleep 2
    echo -e "${yellow}$ss_link${plain}\n"
    print_qr "$ss_link"
  fi
}

resvmess_tcp() {
  [[ -z "$port_vm_tcp" ]] && return 0
  echo
  white "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~"
  server_ip=$(cat "$SBFOLDER/server_ip.log" 2>/dev/null)
  if [[ "$server_ip" = "dual" ]]; then
    local v4_addr=$(cat "$SBFOLDER/v4.log" 2>/dev/null)
    local v6_addr=$(cat "$SBFOLDER/v6.log" 2>/dev/null)
    local vm_tcp_link_v4="vmess://$(echo '{"add":"'$v4_addr'","aid":"0","host":"","id":"'$uuid_vm_tcp'","net":"tcp","path":"","port":"'$port_vm_tcp'","ps":"vm-tcp-'$hostname'-IPV4","tls":"","sni":"","type":"none","v":"2"}' | base64 -w 0)"
    local vm_tcp_link_v6="vmess://$(echo '{"add":"['$v6_addr']","aid":"0","host":"","id":"'$uuid_vm_tcp'","net":"tcp","path":"","port":"'$port_vm_tcp'","ps":"vm-tcp-'$hostname'-IPV6","tls":"","sni":"","type":"none","v":"2"}' | base64 -w 0)"
    echo -e "$vm_tcp_link_v4\n$vm_tcp_link_v6" > "$SBFOLDER/vm_tcp.txt"
    red "🚀【 VMess-TCP-IPV4 】节点信息如下：" && sleep 1
    echo -e "${yellow}$vm_tcp_link_v4${plain}\n"
    print_qr "$vm_tcp_link_v4"
    red "🚀【 VMess-TCP-IPV6 】节点信息如下：" && sleep 1
    echo -e "${yellow}$vm_tcp_link_v6${plain}\n"
    print_qr "$vm_tcp_link_v6"
  else
    local ip_tag="IPV4"
    if [[ "$server_ip" =~ : ]]; then ip_tag="IPV6"; fi
    local vm_tcp_link="vmess://$(echo '{"add":"'$server_ip'","aid":"0","host":"","id":"'$uuid_vm_tcp'","net":"tcp","path":"","port":"'$port_vm_tcp'","ps":"vm-tcp-'$hostname'-'$ip_tag'","tls":"","sni":"","type":"none","v":"2"}' | base64 -w 0)"
    echo "$vm_tcp_link" > "$SBFOLDER/vm_tcp.txt"
    red "🚀【 VMess-TCP-$ip_tag 】节点信息如下：" && sleep 2
    echo -e "${yellow}$vm_tcp_link${plain}\n"
    print_qr "$vm_tcp_link"
  fi
}

resvmess_http() {
  [[ -z "$port_vm_http" ]] && return 0
  echo
  white "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~"
  server_ip=$(cat "$SBFOLDER/server_ip.log" 2>/dev/null)
  if [[ "$server_ip" = "dual" ]]; then
    local v4_addr=$(cat "$SBFOLDER/v4.log" 2>/dev/null)
    local v6_addr=$(cat "$SBFOLDER/v6.log" 2>/dev/null)
    local vm_http_link_v4="vmess://$(echo '{"add":"'$v4_addr'","aid":"0","host":"","id":"'$uuid_vm_http'","net":"tcp","path":"","port":"'$port_vm_http'","ps":"vm-http-'$hostname'-IPV4","tls":"","sni":"","type":"http","v":"2"}' | base64 -w 0)"
    local vm_http_link_v6="vmess://$(echo '{"add":"['$v6_addr']","aid":"0","host":"","id":"'$uuid_vm_http'","net":"tcp","path":"","port":"'$port_vm_http'","ps":"vm-http-'$hostname'-IPV6","tls":"","sni":"","type":"http","v":"2"}' | base64 -w 0)"
    echo -e "$vm_http_link_v4\n$vm_http_link_v6" > "$SBFOLDER/vm_http.txt"
    red "🚀【 VMess-HTTP-IPV4 】节点信息如下：" && sleep 1
    echo -e "${yellow}$vm_http_link_v4${plain}\n"
    print_qr "$vm_http_link_v4"
    red "🚀【 VMess-HTTP-IPV6 】节点信息如下：" && sleep 1
    echo -e "${yellow}$vm_http_link_v6${plain}\n"
    print_qr "$vm_http_link_v6"
  else
    local ip_tag="IPV4"
    if [[ "$server_ip" =~ : ]]; then ip_tag="IPV6"; fi
    local vm_http_link="vmess://$(echo '{"add":"'$server_ip'","aid":"0","host":"","id":"'$uuid_vm_http'","net":"tcp","path":"","port":"'$port_vm_http'","ps":"vm-http-'$hostname'-'$ip_tag'","tls":"","sni":"","type":"http","v":"2"}' | base64 -w 0)"
    echo "$vm_http_link" > "$SBFOLDER/vm_http.txt"
    red "🚀【 VMess-HTTP-$ip_tag 】节点信息如下：" && sleep 2
    echo -e "${yellow}$vm_http_link${plain}\n"
    print_qr "$vm_http_link"
  fi
}

resvmess_quic() {
  [[ -z "$port_vm_quic" ]] && return 0
  use_proto_cert "vmess-quic-sb"
  echo
  white "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~"
  server_ip=$(cat "$SBFOLDER/server_ip.log" 2>/dev/null)
  if [[ "$server_ip" = "dual" ]]; then
    local v4_addr=$(cat "$SBFOLDER/v4.log" 2>/dev/null)
    local v6_addr=$(cat "$SBFOLDER/v6.log" 2>/dev/null)
    local vm_quic_link_v4="vmess://$(echo '{"add":"'$v4_addr'","aid":"0","host":"","id":"'$uuid_vm_quic'","net":"quic","path":"","port":"'$port_vm_quic'","ps":"vm-quic-'$hostname'-IPV4","tls":"tls","sni":"'$tls_sni'","alpn":"h3","type":"none","v":"2"}' | base64 -w 0)"
    local vm_quic_link_v6="vmess://$(echo '{"add":"['$v6_addr']","aid":"0","host":"","id":"'$uuid_vm_quic'","net":"quic","path":"","port":"'$port_vm_quic'","ps":"vm-quic-'$hostname'-IPV6","tls":"tls","sni":"'$tls_sni'","alpn":"h3","type":"none","v":"2"}' | base64 -w 0)"
    echo -e "$vm_quic_link_v4\n$vm_quic_link_v6" > "$SBFOLDER/vm_quic.txt"
    red "🚀【 VMess-QUIC-IPV4 】节点信息如下：" && sleep 1
    echo -e "${yellow}$vm_quic_link_v4${plain}\n"
    print_qr "$vm_quic_link_v4"
    red "🚀【 VMess-QUIC-IPV6 】节点信息如下：" && sleep 1
    echo -e "${yellow}$vm_quic_link_v6${plain}\n"
    print_qr "$vm_quic_link_v6"
  else
    local ip_tag="IPV4"
    if [[ "$server_ip" =~ : ]]; then ip_tag="IPV6"; fi
    local vm_quic_link="vmess://$(echo '{"add":"'$server_ip'","aid":"0","host":"","id":"'$uuid_vm_quic'","net":"quic","path":"","port":"'$port_vm_quic'","ps":"vm-quic-'$hostname'-'$ip_tag'","tls":"tls","sni":"'$tls_sni'","alpn":"h3","type":"none","v":"2"}' | base64 -w 0)"
    echo "$vm_quic_link" > "$SBFOLDER/vm_quic.txt"
    red "🚀【 VMess-QUIC-$ip_tag 】节点信息如下：" && sleep 2
    echo -e "${yellow}$vm_quic_link${plain}\n"
    print_qr "$vm_quic_link"
  fi
}

resvmess_h2_tls() {
  [[ -z "$port_vm_h2_tls" ]] && return 0
  use_proto_cert "vmess-h2-tls-sb"
  echo
  white "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~"
  server_ip=$(cat "$SBFOLDER/server_ip.log" 2>/dev/null)
  
  local caddy_active=false
  [[ -f /usr/local/bin/caddy ]] && caddy_active=true

  local p_vm_h2="$port_vm_h2_tls"
  local s_ip_h2="$server_ip"
  local h2_sni="$tls_sni"
  if $caddy_active; then
    [[ "$(get_proto_mode "vmess-h2-tls-sb")" == "caddy" ]] && p_vm_h2="443"
    if [[ "$link_cert_type" == "domain" ]]; then
      s_ip_h2="$tls_sni"
    fi
  fi

  if [[ "$server_ip" = "dual" ]]; then
    local v4_addr=$(cat "$SBFOLDER/v4.log" 2>/dev/null)
    local v6_addr=$(cat "$SBFOLDER/v6.log" 2>/dev/null)
    local s_v4_h2="$v4_addr"
    local s_v6_h2="[$v6_addr]"
    if $caddy_active && [[ "$link_cert_type" == "domain" ]]; then
      s_v4_h2="$tls_sni"
      s_v6_h2="$tls_sni"
    fi
    local vm_h2_link_v4="vmess://$(echo '{"add":"'$s_v4_h2'","aid":"0","host":"'$h2_sni'","id":"'$uuid_vm_h2_tls'","net":"h2","path":"'$path_vm_h2_tls'","port":"'$p_vm_h2'","ps":"vm-h2-tls-'$hostname'-IPV4","tls":"tls","sni":"'$h2_sni'","type":"none","v":"2"}' | base64 -w 0)"
    local vm_h2_link_v6="vmess://$(echo '{"add":"'$s_v6_h2'","aid":"0","host":"'$h2_sni'","id":"'$uuid_vm_h2_tls'","net":"h2","path":"'$path_vm_h2_tls'","port":"'$p_vm_h2'","ps":"vm-h2-tls-'$hostname'-IPV6","tls":"tls","sni":"'$h2_sni'","type":"none","v":"2"}' | base64 -w 0)"
    echo -e "$vm_h2_link_v4\n$vm_h2_link_v6" > "$SBFOLDER/vm_h2_tls.txt"
    red "🚀【 VMess-H2-TLS-IPV4 】节点信息如下：" && sleep 1
    echo -e "${yellow}$vm_h2_link_v4${plain}\n"
    print_qr "$vm_h2_link_v4"
    red "🚀【 VMess-H2-TLS-IPV6 】节点信息如下：" && sleep 1
    echo -e "${yellow}$vm_h2_link_v6${plain}\n"
    print_qr "$vm_h2_link_v6"
  else
    local ip_tag="IPV4"
    if [[ "$server_ip" =~ : ]]; then ip_tag="IPV6"; fi
    local vm_h2_link="vmess://$(echo '{"add":"'$s_ip_h2'","aid":"0","host":"'$h2_sni'","id":"'$uuid_vm_h2_tls'","net":"h2","path":"'$path_vm_h2_tls'","port":"'$p_vm_h2'","ps":"vm-h2-tls-'$hostname'-'$ip_tag'","tls":"tls","sni":"'$h2_sni'","type":"none","v":"2"}' | base64 -w 0)"
    echo "$vm_h2_link" > "$SBFOLDER/vm_h2_tls.txt"
    red "🚀【 VMess-H2-TLS-$ip_tag 】节点信息如下：" && sleep 2
    echo -e "${yellow}$vm_h2_link${plain}\n"
    print_qr "$vm_h2_link"
  fi
}

resvless_h2_tls() {
  [[ -z "$port_vl_h2_tls" ]] && return 0
  use_proto_cert "vless-h2-tls-sb"
  echo
  white "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~"
  server_ip=$(cat "$SBFOLDER/server_ip.log" 2>/dev/null)
  local vl_tls_params=$(link_tls_params)

  local caddy_active=false
  [[ -f /usr/local/bin/caddy ]] && caddy_active=true

  local p_vl_h2="$port_vl_h2_tls"
  local s_ip_h2="$server_ip"
  local h2_sni="$tls_sni"
  if $caddy_active; then
    [[ "$(get_proto_mode "vless-h2-tls-sb")" == "caddy" ]] && p_vl_h2="443"
    if [[ "$link_cert_type" == "domain" ]]; then
      s_ip_h2="$tls_sni"
    fi
  fi

  if [[ "$server_ip" = "dual" ]]; then
    local v4_addr=$(cat "$SBFOLDER/v4.log" 2>/dev/null)
    local v6_addr=$(cat "$SBFOLDER/v6.log" 2>/dev/null)
    local s_v4_h2="$v4_addr"
    local s_v6_h2="[$v6_addr]"
    if $caddy_active && [[ "$link_cert_type" == "domain" ]]; then
      s_v4_h2="$tls_sni"
      s_v6_h2="$tls_sni"
    fi
    local vl_h2_link_v4="vless://$uuid_vl_h2@$s_v4_h2:$p_vl_h2?encryption=none&security=tls&sni=$h2_sni&type=h2&host=$h2_sni&path=${epath_vl_h2}&${vl_tls_params}#vl-h2-tls-$hostname-IPV4"
    local vl_h2_link_v6="vless://$uuid_vl_h2@$s_v6_h2:$p_vl_h2?encryption=none&security=tls&sni=$h2_sni&type=h2&host=$h2_sni&path=${epath_vl_h2}&${vl_tls_params}#vl-h2-tls-$hostname-IPV6"
    echo -e "$vl_h2_link_v4\n$vl_h2_link_v6" > "$SBFOLDER/vl_h2_tls.txt"
    red "🚀【 VLESS-H2-TLS-IPV4 】节点信息如下：" && sleep 1
    echo -e "${yellow}$vl_h2_link_v4${plain}\n"
    print_qr "$vl_h2_link_v4"
    red "🚀【 VLESS-H2-TLS-IPV6 】节点信息如下：" && sleep 1
    echo -e "${yellow}$vl_h2_link_v6${plain}\n"
    print_qr "$vl_h2_link_v6"
  else
    local ip_tag="IPV4"
    if [[ "$server_ip" =~ : ]]; then ip_tag="IPV6"; fi
    local vl_h2_link="vless://$uuid_vl_h2@$(format_uri_host "$s_ip_h2"):$p_vl_h2?encryption=none&security=tls&sni=$h2_sni&type=h2&host=$h2_sni&path=${epath_vl_h2}&${vl_tls_params}#vl-h2-tls-$hostname-$ip_tag"
    echo "$vl_h2_link" > "$SBFOLDER/vl_h2_tls.txt"
    red "🚀【 VLESS-H2-TLS-$ip_tag 】节点信息如下：" && sleep 2
    echo -e "${yellow}$vl_h2_link${plain}\n"
    print_qr "$vl_h2_link"
  fi
}

restrojan_h2_tls() {
  [[ -z "$port_tr_h2_tls" ]] && return 0
  use_proto_cert "trojan-h2-tls-sb"
  echo
  white "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~"
  server_ip=$(cat "$SBFOLDER/server_ip.log" 2>/dev/null | tr -d '[]')

  local caddy_active=false
  [[ -f /usr/local/bin/caddy ]] && caddy_active=true

  local p_tr_h2="$port_tr_h2_tls"
  local s_ip_h2="$server_ip"
  local h2_sni="$tls_sni"
  if $caddy_active; then
    [[ "$(get_proto_mode "trojan-h2-tls-sb")" == "caddy" ]] && p_tr_h2="443"
    if [[ "$link_cert_type" == "domain" ]]; then
      s_ip_h2="$tls_sni"
    fi
  fi

  if [[ "$server_ip" = "dual" ]]; then
    local v4_addr=$(cat "$SBFOLDER/v4.log" 2>/dev/null)
    local v6_addr=$(cat "$SBFOLDER/v6.log" 2>/dev/null)
    local s_v4_h2="$v4_addr"
    local s_v6_h2="[$v6_addr]"
    if $caddy_active && [[ "$link_cert_type" == "domain" ]]; then
      s_v4_h2="$tls_sni"
      s_v6_h2="$tls_sni"
    fi
    local tr_h2_link_v4="trojan://$uuid_tr_h2_tls@$s_v4_h2:$p_tr_h2?security=tls&sni=$h2_sni&type=h2&host=$h2_sni&path=${epath_tr_h2_tls}#tr-h2-tls-$hostname-IPV4"
    local tr_h2_link_v6="trojan://$uuid_tr_h2_tls@$s_v6_h2:$p_tr_h2?security=tls&sni=$h2_sni&type=h2&host=$h2_sni&path=${epath_tr_h2_tls}#tr-h2-tls-$hostname-IPV6"
    echo -e "$tr_h2_link_v4\n$tr_h2_link_v6" > "$SBFOLDER/tr_h2_tls.txt"
    red "🚀【 Trojan-H2-TLS-IPV4 】节点信息如下：" && sleep 1
    echo -e "${yellow}$tr_h2_link_v4${plain}\n"
    print_qr "$tr_h2_link_v4"
    red "🚀【 Trojan-H2-TLS-IPV6 】节点信息如下：" && sleep 1
    echo -e "${yellow}$tr_h2_link_v6${plain}\n"
    print_qr "$tr_h2_link_v6"
  else
    local ip_tag="IPV4"
    if [[ "$server_ip" =~ : ]]; then ip_tag="IPV6"; fi
    local tr_h2_link="trojan://$uuid_tr_h2_tls@$(format_uri_host "$s_ip_h2"):$p_tr_h2?security=tls&sni=$h2_sni&type=h2&host=$h2_sni&path=${epath_tr_h2_tls}#tr-h2-tls-$hostname-$ip_tag"
    echo "$tr_h2_link" > "$SBFOLDER/tr_h2_tls.txt"
    red "🚀【 Trojan-H2-TLS-$ip_tag 】节点信息如下：" && sleep 2
    echo -e "${yellow}$tr_h2_link${plain}\n"
    print_qr "$tr_h2_link"
  fi
}

resvless_h2_re() {
  [[ -z "$port_vl_h2_re" ]] && return 0
  local re_fp=$(get_reality_fp "vl_h2_re")
  echo
  white "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~"
  server_ip=$(cat "$SBFOLDER/server_ip.log" 2>/dev/null | tr -d '[]')
  if [[ "$server_ip" = "dual" ]]; then
    local v4_addr=$(cat "$SBFOLDER/v4.log" 2>/dev/null)
    local v6_addr=$(cat "$SBFOLDER/v6.log" 2>/dev/null)
    local vl_h2_re_link_v4="vless://$uuid_vl_h2_re@$v4_addr:$port_vl_h2_re?encryption=none&security=reality&sni=$vl_name&fp=$re_fp&pbk=$public_key&sid=$short_id&type=h2&path=${epath_vl_h2_re}#vl-h2-reality-$hostname-IPV4"
    local vl_h2_re_link_v6="vless://$uuid_vl_h2_re@[$v6_addr]:$port_vl_h2_re?encryption=none&security=reality&sni=$vl_name&fp=$re_fp&pbk=$public_key&sid=$short_id&type=h2&path=${epath_vl_h2_re}#vl-h2-reality-$hostname-IPV6"
    echo -e "$vl_h2_re_link_v4\n$vl_h2_re_link_v6" > "$SBFOLDER/vl_h2_reality.txt"
    red "🚀【 VLESS-HTTP2-REALITY-IPV4 】节点信息如下：" && sleep 1
    echo -e "${yellow}$vl_h2_re_link_v4${plain}\n"
    print_qr "$vl_h2_re_link_v4"
    red "🚀【 VLESS-HTTP2-REALITY-IPV6 】节点信息如下：" && sleep 1
    echo -e "${yellow}$vl_h2_re_link_v6${plain}\n"
    print_qr "$vl_h2_re_link_v6"
  else
    local ip_tag="IPV4"
    if [[ "$server_ip" =~ : ]]; then ip_tag="IPV6"; fi
    local vl_h2_re_link="vless://$uuid_vl_h2_re@$(format_uri_host "$server_ip"):$port_vl_h2_re?encryption=none&security=reality&sni=$vl_name&fp=$re_fp&pbk=$public_key&sid=$short_id&type=h2&path=${epath_vl_h2_re}#vl-h2-reality-$hostname-$ip_tag"
    echo "$vl_h2_re_link" > "$SBFOLDER/vl_h2_reality.txt"
    red "🚀【 VLESS-HTTP2-REALITY-$ip_tag 】节点信息如下：" && sleep 2
    echo -e "${yellow}$vl_h2_re_link${plain}\n"
    print_qr "$vl_h2_re_link"
  fi
}

ressocks() {
  [[ -z "$port_socks" ]] && return 0
  echo
  white "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~"
  server_ip=$(cat "$SBFOLDER/server_ip.log" 2>/dev/null | tr -d '[]')
  if [[ "$server_ip" = "dual" ]]; then
    local v4_addr=$(cat "$SBFOLDER/v4.log" 2>/dev/null)
    local v6_addr=$(cat "$SBFOLDER/v6.log" 2>/dev/null)
    local socks_link_v4="socks://$socks_username:$socks_password@$v4_addr:$port_socks#socks-$hostname-IPV4"
    local socks_link_v6="socks://$socks_username:$socks_password@[$v6_addr]:$port_socks#socks-$hostname-IPV6"
    echo -e "$socks_link_v4\n$socks_link_v6" > "$SBFOLDER/socks.txt"
    red "🚀【 Socks5-IPV4 】代理信息如下：" && sleep 1
    echo -e "${yellow}$socks_link_v4${plain}\n"
    red "🚀【 Socks5-IPV6 】代理信息如下：" && sleep 1
    echo -e "${yellow}$socks_link_v6${plain}\n"
    print_qr "$socks_link_v4"
  else
    local ip_tag="IPV4"
    if [[ "$server_ip" =~ : ]]; then ip_tag="IPV6"; fi
    local socks_link="socks://$socks_username:$socks_password@$(format_uri_host "$server_ip"):$port_socks#socks-$hostname-$ip_tag"
    echo "$socks_link" > "$SBFOLDER/socks.txt"
    red "🚀【 Socks5-$ip_tag 】代理信息如下：" && sleep 2
    echo -e "${yellow}$socks_link${plain}\n"
    green "客户端地址：$server_ip"
    green "客户端端口：$port_socks"
    green "客户端用户名：$socks_username"
    green "客户端密码：$socks_password"
    echo
    print_qr "$socks_link"
  fi
}

sb_client() {
  # This builds the complete client configurations for SFA/SFI/SFW and Clash Meta (Mihomo)
  # dynamically utilizing jq, reducing 1000+ lines of duplicate templates.

  local cert_content="" cl_tls_common="" cl_tls_caddy=""

  local caddy_active=false
  [[ -f /usr/local/bin/caddy ]] && caddy_active=true

  # Helper variables for Caddy port/server overrides
  local cl_p_vl_ws="$port_vl_ws_tls"
  local cl_p_vl_hu="$port_vl_hu_tls"
  local cl_p_vl_h2="$port_vl_h2_tls"
  local cl_p_vm_ws="$port_vm_ws_tls"
  local cl_p_vm_hu="$port_vm_hu_tls"
  local cl_p_vm_h2="$port_vm_h2_tls"
  local cl_p_tr_ws="$port_tr_ws_tls"
  local cl_p_tr_hu="$port_tr_hu_tls"
  local cl_p_tr_h2="$port_tr_h2_tls"

  if $caddy_active; then
    [[ "$(get_proto_mode "vless-ws-tls-sb")" == "caddy" ]] && cl_p_vl_ws="443"
    [[ "$(get_proto_mode "vless-hu-tls-sb")" == "caddy" ]] && cl_p_vl_hu="443"
    [[ "$(get_proto_mode "vless-h2-tls-sb")" == "caddy" ]] && cl_p_vl_h2="443"
    [[ "$(get_proto_mode "vmess-ws-tls-sb")" == "caddy" ]] && cl_p_vm_ws="443"
    [[ "$(get_proto_mode "vmess-hu-tls-sb")" == "caddy" ]] && cl_p_vm_hu="443"
    [[ "$(get_proto_mode "vmess-h2-tls-sb")" == "caddy" ]] && cl_p_vm_h2="443"
    [[ "$(get_proto_mode "trojan-ws-tls-sb")" == "caddy" ]] && cl_p_tr_ws="443"
    [[ "$(get_proto_mode "trojan-hu-tls-sb")" == "caddy" ]] && cl_p_tr_hu="443"
    [[ "$(get_proto_mode "trojan-h2-tls-sb")" == "caddy" ]] && cl_p_tr_h2="443"
  fi

  # 1. BASE TEMPLATE FOR CLIENT (SING-BOX)
  local base_client_template='{
    "log": { "disabled": false, "level": "info", "timestamp": true },
    "experimental": {
      "cache_file": { "enabled": true, "path": "./cache.db", "store_fakeip": true },
      "clash_api": { "external_controller": "127.0.0.1:9090", "external_ui": "ui", "default_mode": "Rule" }
    },
    "dns": {
      "servers": [
        { "tag": "aliDns", "type": "https", "server": "dns.alidns.com", "path": "/dns-query", "domain_resolver": "local" },
        { "tag": "local", "type": "udp", "server": "223.5.5.5" },
        { "tag": "proxyDns", "type": "https", "server": "dns.google", "path": "/dns-query", "domain_resolver": "aliDns", "detour": "proxy" },
        { "type": "fakeip", "tag": "fakeip", "inet4_range": "198.18.0.0/15", "inet6_range": "fc00::/18" }
      ],
      "rules": [
        { "rule_set": "geosite-cn", "clash_mode": "Rule", "server": "aliDns" },
        { "clash_mode": "Direct", "server": "local" },
        { "clash_mode": "Global", "server": "proxyDns" },
        { "query_type": ["A", "AAAA"], "server": "fakeip" }
      ],
      "final": "proxyDns",
      "strategy": "prefer_ipv4"
    },
    "inbounds": [
      { "type": "tun", "tag": "tun-in", "address": ["172.19.0.1/30", "fd00::1/126"], "auto_route": true, "strict_route": true }
    ],
    "route": {
      "rules": [
        { "inbound": "tun-in", "action": "sniff" },
        { "type": "logical", "mode": "or", "rules": [ { "port": 53 }, { "protocol": "dns" } ], "action": "hijack-dns" },
        { "clash_mode": "Global", "outbound": "proxy" },
        { "rule_set": "geosite-cn", "clash_mode": "Rule", "outbound": "direct" },
        { "rule_set": "geoip-cn", "clash_mode": "Rule", "outbound": "direct" },
        { "ip_is_private": true, "clash_mode": "Rule", "outbound": "direct" },
        { "clash_mode": "Direct", "outbound": "direct" }
      ],
      "rule_set": [
        { "tag": "geosite-cn", "type": "remote", "format": "binary", "url": "https://cdn.jsdelivr.net/gh/MetaCubeX/meta-rules-dat@sing/geo/geosite/geolocation-cn.srs", "download_detour": "direct" },
        { "tag": "geoip-cn", "type": "remote", "format": "binary", "url": "https://cdn.jsdelivr.net/gh/MetaCubeX/meta-rules-dat@sing/geo/geoip/cn.srs", "download_detour": "direct" }
      ],
      "final": "proxy",
      "auto_detect_interface": true,
      "default_domain_resolver": { "server": "aliDns" }
    },
    "outbounds": []
  }'

  local outs='[]'
  local v4_addr=$(cat "$SBFOLDER/v4.log" 2>/dev/null)
  local v6_addr=$(cat "$SBFOLDER/v6.log" 2>/dev/null)
  if [[ "$server_ipcl" = "dual" ]]; then
    if [[ -z "$v4_addr" || -z "$v6_addr" ]]; then
      v4v6
      v4_addr="$v4"
      v6_addr="$v6"
    fi
  fi

  add_sb_outbound() {
    local tag="$1"
    local type="$2"
    local server="$(echo "$3" | tr -d '[]')"
    local port="$4"
    local extra_json="$5"
    local server_ports_json="${6:-}"
    
    if [[ -n "$server_ports_json" && "$server_ports_json" != "[]" && "$server_ports_json" != "null" ]]; then
      outs=$(echo "$outs" | jq --arg tag "$tag" --arg type "$type" --arg server "$server" --argjson sports "$server_ports_json" --argjson extra "$extra_json" \
        '. + [{
          "type": $type,
          "tag": $tag,
          "server": $server,
          "server_ports": $sports
        } + $extra]')
    else
      outs=$(echo "$outs" | jq --arg tag "$tag" --arg type "$type" --arg server "$server" --arg port "$port" --argjson extra "$extra_json" \
        '. + [{
          "type": $type,
          "tag": $tag,
          "server": $server,
          "server_port": ($port | tonumber)
        } + $extra]')
    fi
  }

  local clash_proxies=""
  local clash_tags=()
  
  add_clash_proxy() {
    local name="$1"
    local type="$2"
    local server="$(echo "$3" | tr -d '[]')"
    local port="$4"
    local extra_yaml="$5"
    local ports_yaml="${6:-}"
    
    local port_line="  port: $port"
    if [[ -n "$ports_yaml" ]]; then
      port_line="  ports: $ports_yaml"
    fi
    
    clash_proxies+="- name: $name
  type: $type
  server: $server
$port_line
  udp: true
$extra_yaml\n\n"
    clash_tags+=("$name")
  }

  resolve_servers() {
    local var_port="$1"
    local default_server="$2"
    if [[ -z "$var_port" ]]; then
      return 0
    fi
    if [[ -f "$SBFOLDER/cfvmadd_local.txt" ]]; then
      local local_cdn=$(cat "$SBFOLDER/cfvmadd_local.txt" 2>/dev/null | tr -d '[]')
      echo "single|$local_cdn"
    else
      local is_domain=false
      if [[ "$link_cert_type" == "domain" && -n "$ym_domain" && "$ym_domain" != "$(get_self_domain)" ]]; then
        if ! [[ "$ym_domain" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
          is_domain=true
        fi
      fi
      if $is_domain; then
        echo "single|${ym_domain#\*.}"
      elif [[ "$server_ipcl" = "dual" ]]; then
        echo "v4|$v4_addr v6|$v6_addr"
      else
        local server_ip=$(get_server_ip | tr -d '[]')
        local clean_def=$(echo "$default_server" | tr -d '[]')
        echo "single|${server_ip:-$clean_def}"
      fi
    fi
  }

  # 按协议实际使用的证书准备 TLS 参数
  use_client_cert() {
    use_proto_cert "$1"
    cert_content=""
    cl_tls_common="  skip-cert-verify: false"
    cl_tls_caddy="  skip-cert-verify: false"
    [[ "$is_self_signed" == "true" ]] || return 0
    local f
    for f in ca.pem self_cert.pem cert.pem; do
      [[ -s "$SBFOLDER/$f" ]] || continue
      cert_content=$(awk '/-----BEGIN CERTIFICATE-----/{flag=1} flag{print} /-----END CERTIFICATE-----/{flag=0; exit}' "$SBFOLDER/$f")
      break
    done
    cl_tls_common="  skip-cert-verify: false
  ca-str: |
$(echo "$cert_content" | sed 's/^/    /')"
    cl_tls_caddy="$cl_tls_common"
    $caddy_active && cl_tls_caddy="  skip-cert-verify: true"
    return 0
  }

  # 1. VLESS Reality
  if [[ -n "$port_vl_re" ]]; then
    use_client_cert "vless-reality-sb"
    local re_fp=$(get_reality_fp "vl_re")
    local cl_re_kex=""
    [[ "$(get_reality_kex "vl_re")" == "x25519mlkem768" ]] && cl_re_kex=$'\n    support-x25519mlkem768: true'
    local servers_list=$(resolve_servers "$port_vl_re" "$server_ipcl")
    for s_info in $servers_list; do
      local s_type=$(echo "$s_info" | cut -d'|' -f1)
      local s_addr=$(echo "$s_info" | cut -d'|' -f2)
      local ip_tag="IPV4"
      if [[ "$s_type" == "v6" || "$s_addr" =~ : ]]; then ip_tag="IPV6"; fi
      local suffix="-$hostname-$ip_tag"
      
      local vl_re_extra=$(jq -n --arg uuid "$uuid_vl_re" --arg name "$vl_name" --arg pbk "$public_key" --arg sid "$short_id" --arg fp "$re_fp" \
        '{uuid: $uuid, flow: "xtls-rprx-vision", tls: {enabled: true, server_name: $name, utls: {enabled: true, fingerprint: $fp}, reality: {enabled: true, public_key: $pbk, short_id: $sid}}}')
      add_sb_outbound "vless-reality${suffix}" "vless" "$s_addr" "$port_vl_re" "$vl_re_extra"
      
      local cl_vl_re_opts="  uuid: $uuid_vl_re
  network: tcp
  tls: true
  flow: xtls-rprx-vision
  servername: $vl_name
  reality-opts:
    public-key: $public_key
    short-id: $short_id$cl_re_kex
  client-fingerprint: $re_fp"
      add_clash_proxy "vless-reality${suffix}" "vless" "$s_addr" "$port_vl_re" "$cl_vl_re_opts"
    done
  fi

  # 2. VLESS WS TLS
  if [[ -n "$port_vl_ws_tls" ]]; then
    use_client_cert "vless-ws-tls-sb"
    local servers_list=$(resolve_servers "$cl_p_vl_ws" "$tls_sni")
    for s_info in $servers_list; do
      local s_type=$(echo "$s_info" | cut -d'|' -f1)
      local s_addr=$(echo "$s_info" | cut -d'|' -f2)
      local ip_tag="IPV4"
      if [[ "$s_type" == "v6" || "$s_addr" =~ : ]]; then ip_tag="IPV6"; fi
      local suffix="-$hostname-$ip_tag"
      local node_sni="$tls_sni"
      [[ "$link_cert_type" == "ip" ]] && node_sni="$s_addr"
      
      local vl_ws_extra=$(jq -n --arg uuid "$uuid_vl_ws" --arg path "$path_vl_ws" --arg sni "$node_sni" --argjson is_self "$is_self_signed" --arg cert "$cert_content" \
        '{uuid: $uuid, transport: {type: "ws", path: $path}, tls: ({enabled: true, server_name: $sni, insecure: false, utls: {enabled: true, fingerprint: "chrome"}} + (if $is_self and ($cert | length) > 0 then {certificate: [$cert]} else {} end))}')
      add_sb_outbound "vless-ws-tls${suffix}" "vless" "$s_addr" "$cl_p_vl_ws" "$vl_ws_extra"
      
      local cl_vl_ws_opts="  uuid: $uuid_vl_ws
  network: ws
  tls: true
  servername: $node_sni
$cl_tls_caddy
  ws-opts:
    path: \"/${path_vl_ws}\"
    headers:
      Host: $node_sni"
      add_clash_proxy "vless-ws-tls${suffix}" "vless" "$s_addr" "$cl_p_vl_ws" "$cl_vl_ws_opts"
    done
  fi

  # 3. VLESS HTTPUpgrade TLS
  if [[ -n "$port_vl_hu_tls" ]]; then
    use_client_cert "vless-hu-tls-sb"
    local servers_list=$(resolve_servers "$cl_p_vl_hu" "$tls_sni")
    for s_info in $servers_list; do
      local s_type=$(echo "$s_info" | cut -d'|' -f1)
      local s_addr=$(echo "$s_info" | cut -d'|' -f2)
      local ip_tag="IPV4"
      if [[ "$s_type" == "v6" || "$s_addr" =~ : ]]; then ip_tag="IPV6"; fi
      local suffix="-$hostname-$ip_tag"
      local node_sni="$tls_sni"
      [[ "$link_cert_type" == "ip" ]] && node_sni="$s_addr"
      
      local vl_hu_extra=$(jq -n --arg uuid "$uuid_vl_hu" --arg path "$path_vl_hu" --arg sni "$node_sni" --argjson is_self "$is_self_signed" --arg cert "$cert_content" \
        '{uuid: $uuid, transport: {type: "httpupgrade", path: $path}, tls: ({enabled: true, server_name: $sni, insecure: false, utls: {enabled: true, fingerprint: "chrome"}} + (if $is_self and ($cert | length) > 0 then {certificate: [$cert]} else {} end))}')
      add_sb_outbound "vless-hu-tls${suffix}" "vless" "$s_addr" "$cl_p_vl_hu" "$vl_hu_extra"
      
      local cl_vl_hu_opts="  uuid: $uuid_vl_hu
  network: httpupgrade
  tls: true
  servername: $node_sni
$cl_tls_caddy
  httpupgrade-opts:
    path: \"/${path_vl_hu}\"
    headers:
      Host: $node_sni"
      add_clash_proxy "vless-hu-tls${suffix}" "vless" "$s_addr" "$cl_p_vl_hu" "$cl_vl_hu_opts"
    done
  fi

  # 4. VMess WS (No TLS)
  if [[ -n "$port_vm_ws" ]]; then
    use_client_cert "vmess-ws-sb"
    local servers_list=$(resolve_servers "$port_vm_ws" "$tls_sni")
    for s_info in $servers_list; do
      local s_type=$(echo "$s_info" | cut -d'|' -f1)
      local s_addr=$(echo "$s_info" | cut -d'|' -f2)
      local ip_tag="IPV4"
      if [[ "$s_type" == "v6" || "$s_addr" =~ : ]]; then ip_tag="IPV6"; fi
      local suffix="-$hostname-$ip_tag"
      
      local vm_ws_extra=$(jq -n --arg uuid "$uuid_vm_ws" --arg path "$path_vm_ws" \
        '{uuid: $uuid, security: "auto", packet_encoding: "packetaddr", transport: {type: "ws", path: $path}}')
      add_sb_outbound "vmess-ws${suffix}" "vmess" "$s_addr" "$port_vm_ws" "$vm_ws_extra"
      
      local cl_vm_ws_opts="  uuid: $uuid_vm_ws
  alterId: 0
  cipher: auto
  network: ws
  tls: false
  ws-opts:
    path: \"/${path_vm_ws}\"
    headers:
      Host: $tls_sni"
      add_clash_proxy "vmess-ws${suffix}" "vmess" "$s_addr" "$port_vm_ws" "$cl_vm_ws_opts"
    done
  fi

  # 5. VMess WS TLS
  if [[ -n "$port_vm_ws_tls" ]]; then
    use_client_cert "vmess-ws-tls-sb"
    local servers_list=$(resolve_servers "$cl_p_vm_ws" "$tls_sni")
    for s_info in $servers_list; do
      local s_type=$(echo "$s_info" | cut -d'|' -f1)
      local s_addr=$(echo "$s_info" | cut -d'|' -f2)
      local ip_tag="IPV4"
      if [[ "$s_type" == "v6" || "$s_addr" =~ : ]]; then ip_tag="IPV6"; fi
      local suffix="-$hostname-$ip_tag"
      local node_sni="$tls_sni"
      [[ "$link_cert_type" == "ip" ]] && node_sni="$s_addr"
      
      local vm_ws_tls_extra=$(jq -n --arg uuid "$uuid_vm_ws_tls" --arg path "$path_vm_ws_tls" --arg sni "$node_sni" --argjson is_self "$is_self_signed" --arg cert "$cert_content" \
        '{uuid: $uuid, security: "auto", packet_encoding: "packetaddr", transport: {type: "ws", path: $path}, tls: ({enabled: true, server_name: $sni, insecure: false, utls: {enabled: true, fingerprint: "chrome"}} + (if $is_self and ($cert | length) > 0 then {certificate: [$cert]} else {} end))}')
      add_sb_outbound "vmess-ws-tls${suffix}" "vmess" "$s_addr" "$cl_p_vm_ws" "$vm_ws_tls_extra"
      
      local cl_vm_ws_tls_opts="  uuid: $uuid_vm_ws_tls
  alterId: 0
  cipher: auto
  network: ws
  tls: true
  servername: $node_sni
$cl_tls_caddy
  ws-opts:
    path: \"/${path_vm_ws_tls}\"
    headers:
      Host: $node_sni"
      add_clash_proxy "vmess-ws-tls${suffix}" "vmess" "$s_addr" "$cl_p_vm_ws" "$cl_vm_ws_tls_opts"
    done
  fi

  # 6. VMess HTTPUpgrade TLS
  if [[ -n "$port_vm_hu_tls" ]]; then
    use_client_cert "vmess-hu-tls-sb"
    local servers_list=$(resolve_servers "$cl_p_vm_hu" "$tls_sni")
    for s_info in $servers_list; do
      local s_type=$(echo "$s_info" | cut -d'|' -f1)
      local s_addr=$(echo "$s_info" | cut -d'|' -f2)
      local ip_tag="IPV4"
      if [[ "$s_type" == "v6" || "$s_addr" =~ : ]]; then ip_tag="IPV6"; fi
      local suffix="-$hostname-$ip_tag"
      local node_sni="$tls_sni"
      [[ "$link_cert_type" == "ip" ]] && node_sni="$s_addr"
      
      local vm_hu_tls_extra=$(jq -n --arg uuid "$uuid_vm_hu_tls" --arg path "$path_vm_hu_tls" --arg sni "$node_sni" --argjson is_self "$is_self_signed" --arg cert "$cert_content" \
        '{uuid: $uuid, security: "auto", packet_encoding: "packetaddr", transport: {type: "httpupgrade", path: $path}, tls: ({enabled: true, server_name: $sni, insecure: false, utls: {enabled: true, fingerprint: "chrome"}} + (if $is_self and ($cert | length) > 0 then {certificate: [$cert]} else {} end))}')
      add_sb_outbound "vmess-hu-tls${suffix}" "vmess" "$s_addr" "$cl_p_vm_hu" "$vm_hu_tls_extra"
      
      local cl_vm_hu_tls_opts="  uuid: $uuid_vm_hu_tls
  alterId: 0
  cipher: auto
  network: httpupgrade
  tls: true
  servername: $node_sni
$cl_tls_caddy
  httpupgrade-opts:
    path: \"/${path_vm_hu_tls}\"
    headers:
      Host: $node_sni"
      add_clash_proxy "vmess-hu-tls${suffix}" "vmess" "$s_addr" "$cl_p_vm_hu" "$cl_vm_hu_tls_opts"
    done
  fi

  # 7. Trojan TLS
  if [[ -n "$port_tr_tls" ]]; then
    use_client_cert "trojan-tls-sb"
    local servers_list=$(resolve_servers "$port_tr_tls" "$tls_sni")
    for s_info in $servers_list; do
      local s_type=$(echo "$s_info" | cut -d'|' -f1)
      local s_addr=$(echo "$s_info" | cut -d'|' -f2)
      local ip_tag="IPV4"
      if [[ "$s_type" == "v6" || "$s_addr" =~ : ]]; then ip_tag="IPV6"; fi
      local suffix="-$hostname-$ip_tag"
      local node_sni="$tls_sni"
      [[ "$link_cert_type" == "ip" ]] && node_sni="$s_addr"
      
      local tr_tls_extra=$(jq -n --arg uuid "$uuid_tr_tls" --arg sni "$node_sni" --argjson is_self "$is_self_signed" --arg cert "$cert_content" \
        '{password: $uuid, tls: ({enabled: true, server_name: $sni, insecure: false, utls: {enabled: true, fingerprint: "chrome"}} + (if $is_self and ($cert | length) > 0 then {certificate: [$cert]} else {} end))}')
      add_sb_outbound "trojan-tls${suffix}" "trojan" "$s_addr" "$port_tr_tls" "$tr_tls_extra"
      
      local cl_tr_tls_opts="  password: $uuid_tr_tls
  network: tcp
  tls: true
  servername: $node_sni
$cl_tls_common"
      add_clash_proxy "trojan-tls${suffix}" "trojan" "$s_addr" "$port_tr_tls" "$cl_tr_tls_opts"
    done
  fi

  # 8. Trojan WS TLS
  if [[ -n "$port_tr_ws_tls" ]]; then
    use_client_cert "trojan-ws-tls-sb"
    local servers_list=$(resolve_servers "$cl_p_tr_ws" "$tls_sni")
    for s_info in $servers_list; do
      local s_type=$(echo "$s_info" | cut -d'|' -f1)
      local s_addr=$(echo "$s_info" | cut -d'|' -f2)
      local ip_tag="IPV4"
      if [[ "$s_type" == "v6" || "$s_addr" =~ : ]]; then ip_tag="IPV6"; fi
      local suffix="-$hostname-$ip_tag"
      local node_sni="$tls_sni"
      [[ "$link_cert_type" == "ip" ]] && node_sni="$s_addr"
      
      local tr_ws_extra=$(jq -n --arg uuid "$uuid_tr_ws_tls" --arg path "$path_tr_ws_tls" --arg sni "$node_sni" --argjson is_self "$is_self_signed" --arg cert "$cert_content" \
        '{password: $uuid, transport: {type: "ws", path: $path}, tls: ({enabled: true, server_name: $sni, insecure: false, utls: {enabled: true, fingerprint: "chrome"}} + (if $is_self and ($cert | length) > 0 then {certificate: [$cert]} else {} end))}')
      add_sb_outbound "trojan-ws-tls${suffix}" "trojan" "$s_addr" "$cl_p_tr_ws" "$tr_ws_extra"
      
      local cl_tr_ws_opts="  password: $uuid_tr_ws_tls
  network: ws
  tls: true
  servername: $node_sni
$cl_tls_caddy
  ws-opts:
    path: \"/${path_tr_ws_tls}\"
    headers:
      Host: $node_sni"
      add_clash_proxy "trojan-ws-tls${suffix}" "trojan" "$s_addr" "$cl_p_tr_ws" "$cl_tr_ws_opts"
    done
  fi

  # 9. Trojan HTTPUpgrade TLS
  if [[ -n "$port_tr_hu_tls" ]]; then
    use_client_cert "trojan-hu-tls-sb"
    local servers_list=$(resolve_servers "$cl_p_tr_hu" "$tls_sni")
    for s_info in $servers_list; do
      local s_type=$(echo "$s_info" | cut -d'|' -f1)
      local s_addr=$(echo "$s_info" | cut -d'|' -f2)
      local ip_tag="IPV4"
      if [[ "$s_type" == "v6" || "$s_addr" =~ : ]]; then ip_tag="IPV6"; fi
      local suffix="-$hostname-$ip_tag"
      local node_sni="$tls_sni"
      [[ "$link_cert_type" == "ip" ]] && node_sni="$s_addr"
      
      local tr_hu_extra=$(jq -n --arg uuid "$uuid_tr_hu_tls" --arg path "$path_tr_hu_tls" --arg sni "$node_sni" --argjson is_self "$is_self_signed" --arg cert "$cert_content" \
        '{password: $uuid, transport: {type: "httpupgrade", path: $path}, tls: ({enabled: true, server_name: $sni, insecure: false, utls: {enabled: true, fingerprint: "chrome"}} + (if $is_self and ($cert | length) > 0 then {certificate: [$cert]} else {} end))}')
      add_sb_outbound "trojan-hu-tls${suffix}" "trojan" "$s_addr" "$cl_p_tr_hu" "$tr_hu_extra"
      
      local cl_tr_hu_opts="  password: $uuid_tr_hu_tls
  network: httpupgrade
  tls: true
  servername: $node_sni
$cl_tls_caddy
  httpupgrade-opts:
    path: \"/${path_tr_hu_tls}\"
    headers:
      Host: $node_sni"
      add_clash_proxy "trojan-hu-tls${suffix}" "trojan" "$s_addr" "$cl_p_tr_hu" "$cl_tr_hu_opts"
    done
  fi

  # 10. Shadowsocks (SS-2022)
  if [[ -n "$port_ss" ]]; then
    use_client_cert "shadowsocks-sb"
    local servers_list=$(resolve_servers "$port_ss" "$server_ipcl")
    for s_info in $servers_list; do
      local s_type=$(echo "$s_info" | cut -d'|' -f1)
      local s_addr=$(echo "$s_info" | cut -d'|' -f2)
      local ip_tag="IPV4"
      if [[ "$s_type" == "v6" || "$s_addr" =~ : ]]; then ip_tag="IPV6"; fi
      local suffix="-$hostname-$ip_tag"
      
      local ss_extra=$(jq -n --arg pass "$ss_password" --arg method "${ss_method:-2022-blake3-aes-128-gcm}" \
        '{method: $method, password: $pass}')
      add_sb_outbound "shadowsocks${suffix}" "shadowsocks" "$s_addr" "$port_ss" "$ss_extra"
      
      local cl_ss_opts="  cipher: ${ss_method:-2022-blake3-aes-128-gcm}
  password: $ss_password"
      add_clash_proxy "shadowsocks${suffix}" "ss" "$s_addr" "$port_ss" "$cl_ss_opts"
    done
  fi

  # 11. Hysteria 2
  if [[ -n "$port_hy2" ]]; then
    use_client_cert "hy2-sb"
    local servers_list=$(resolve_servers "$port_hy2" "$cl_hy2_ip")
    for s_info in $servers_list; do
      local s_type=$(echo "$s_info" | cut -d'|' -f1)
      local s_addr=$(echo "$s_info" | cut -d'|' -f2)
      local ip_tag="IPV4"
      if [[ "$s_type" == "v6" || "$s_addr" =~ : ]]; then ip_tag="IPV6"; fi
      local suffix="-$hostname-$ip_tag"
      local cur_hy2_sni="$hy2_name"
      [[ "$link_cert_type" == "ip" ]] && cur_hy2_sni="$s_addr"
      
      local hy2_tls_obj=$(jq -n --arg name "$cur_hy2_sni" --argjson is_self "$is_self_signed" --arg cert "$cert_content" \
        '{enabled: true, server_name: $name, insecure: false, alpn: ["h3"]} + (if $is_self and ($cert | length) > 0 then { certificate: [$cert] } else {} end)')
      local hy2_extra=$(jq -n --arg password "$uuid_hy2" --argjson tls "$hy2_tls_obj" \
        '{password: $password, tls: $tls}')
      if [[ -n "$sbhy2pt" && "$sbhy2pt" != "[]" ]]; then
        add_sb_outbound "hysteria2${suffix}" "hysteria2" "$s_addr" "$port_hy2" "$hy2_extra" "$sbhy2pt"
      else
        add_sb_outbound "hysteria2${suffix}" "hysteria2" "$s_addr" "$port_hy2" "$hy2_extra"
      fi
      
      local cl_hy2_opts="  password: $uuid_hy2
  alpn:
    - h3
  sni: $cur_hy2_sni
$cl_tls_common"
      if [[ "$is_self_signed" = "true" && -n "$SHA256" ]]; then
        cl_hy2_opts+="
  fingerprint: $SHA256"
      fi
      cl_hy2_opts+="
  fast-open: true"
      
      local cl_hy2_ports=""
      if [[ -n "$cmhy2pt" ]]; then
        cl_hy2_ports=$(echo "$port_hy2,$cmhy2pt" | tr ',' '\n' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//' | grep -v '^$' | awk '!seen[$0]++' | paste -sd, -)
      fi
      
      if [[ -n "$cl_hy2_ports" ]]; then
        add_clash_proxy "hysteria2${suffix}" "hysteria2" "$s_addr" "$port_hy2" "$cl_hy2_opts" "$cl_hy2_ports"
      else
        add_clash_proxy "hysteria2${suffix}" "hysteria2" "$s_addr" "$port_hy2" "$cl_hy2_opts"
      fi
    done
  fi

  # 12. Tuic-v5
  if [[ -n "$port_tu" ]]; then
    use_client_cert "tuic5-sb"
    local servers_list=$(resolve_servers "$port_tu" "$cl_tu5_ip")
    for s_info in $servers_list; do
      local s_type=$(echo "$s_info" | cut -d'|' -f1)
      local s_addr=$(echo "$s_info" | cut -d'|' -f2)
      local ip_tag="IPV4"
      if [[ "$s_type" == "v6" || "$s_addr" =~ : ]]; then ip_tag="IPV6"; fi
      local suffix="-$hostname-$ip_tag"
      local cur_tu5_sni="$tu5_name"
      [[ "$link_cert_type" == "ip" ]] && cur_tu5_sni="$s_addr"
      
      local tu5_tls_obj=$(jq -n --arg name "$cur_tu5_sni" --argjson is_self "$is_self_signed" --arg cert "$cert_content" \
        '{enabled: true, server_name: $name, insecure: false, alpn: ["h3"]} + (if $is_self and ($cert | length) > 0 then { certificate: [$cert] } else {} end)')
      local tu_extra=$(jq -n --arg uuid "$uuid_tu" --arg password "$pass_tu" --argjson tls "$tu5_tls_obj" \
        '{uuid: $uuid, password: $password, congestion_control: "bbr", udp_relay_mode: "native", udp_over_stream: false, zero_rtt_handshake: false, heartbeat: "10s", tls: $tls}')
      add_sb_outbound "tuic5${suffix}" "tuic" "$s_addr" "$port_tu" "$tu_extra"
      
      local cl_tu_opts="  uuid: $uuid_tu
  password: $pass_tu
  alpn: [h3]
  disable-sni: $is_self_signed
  reduce-rtt: true
  udp-relay-mode: native
  congestion-controller: bbr
  sni: $cur_tu5_sni
$cl_tls_common"
      add_clash_proxy "tuic5${suffix}" "tuic" "$s_addr" "$port_tu" "$cl_tu_opts"
    done
  fi

  # 13. AnyTLS
  if [[ -n "$port_an" ]]; then
    use_client_cert "anytls-sb"
    local servers_list=$(resolve_servers "$port_an" "$sb_an_ip")
    for s_info in $servers_list; do
      local s_type=$(echo "$s_info" | cut -d'|' -f1)
      local s_addr=$(echo "$s_info" | cut -d'|' -f2)
      local ip_tag="IPV4"
      if [[ "$s_type" == "v6" || "$s_addr" =~ : ]]; then ip_tag="IPV6"; fi
      local suffix="-$hostname-$ip_tag"
      
      local an_tls_obj=$(jq -n --arg name "$an_name" --argjson is_self "$is_self_signed" --arg cert "$cert_content" \
        '{enabled: true, server_name: $name, insecure: false} + (if $is_self and ($cert | length) > 0 then { certificate: [$cert] } else {} end)')
      local an_extra=$(jq -n --arg password "$uuid_an" --argjson tls "$an_tls_obj" \
        '{password: $password, idle_session_check_interval: "30s", idle_session_timeout: "30s", min_idle_session: 5, tls: $tls}')
      add_sb_outbound "anytls${suffix}" "anytls" "$s_addr" "$port_an" "$an_extra"
    done
  fi

  # VMess-TCP
  if [[ -n "$port_vm_tcp" ]]; then
    use_client_cert "vmess-tcp-sb"
    local servers_list=$(resolve_servers "$port_vm_tcp" "$server_ipcl")
    for s_info in $servers_list; do
      local s_type=$(echo "$s_info" | cut -d'|' -f1)
      local s_addr=$(echo "$s_info" | cut -d'|' -f2)
      local ip_tag="IPV4"
      if [[ "$s_type" == "v6" || "$s_addr" =~ : ]]; then ip_tag="IPV6"; fi
      local suffix="-$hostname-$ip_tag"
      local vm_tcp_extra=$(jq -n --arg uuid "$uuid_vm_tcp" '{uuid: $uuid, security: "auto", packet_encoding: "packetaddr"}')
      add_sb_outbound "vmess-tcp${suffix}" "vmess" "$s_addr" "$port_vm_tcp" "$vm_tcp_extra"
      local cl_vm_tcp_opts="  uuid: $uuid_vm_tcp
  alterId: 0
  cipher: auto
  network: tcp
  tls: false"
      add_clash_proxy "vmess-tcp${suffix}" "vmess" "$s_addr" "$port_vm_tcp" "$cl_vm_tcp_opts"
    done
  fi

  # VMess-HTTP
  if [[ -n "$port_vm_http" ]]; then
    use_client_cert "vmess-http-sb"
    local servers_list=$(resolve_servers "$port_vm_http" "$server_ipcl")
    for s_info in $servers_list; do
      local s_type=$(echo "$s_info" | cut -d'|' -f1)
      local s_addr=$(echo "$s_info" | cut -d'|' -f2)
      local ip_tag="IPV4"
      if [[ "$s_type" == "v6" || "$s_addr" =~ : ]]; then ip_tag="IPV6"; fi
      local suffix="-$hostname-$ip_tag"
      local vm_http_extra=$(jq -n --arg uuid "$uuid_vm_http" '{uuid: $uuid, security: "auto", packet_encoding: "packetaddr", transport: {type: "http"}}')
      add_sb_outbound "vmess-http${suffix}" "vmess" "$s_addr" "$port_vm_http" "$vm_http_extra"
      local cl_vm_http_opts="  uuid: $uuid_vm_http
  alterId: 0
  cipher: auto
  network: http
  tls: false"
      add_clash_proxy "vmess-http${suffix}" "vmess" "$s_addr" "$port_vm_http" "$cl_vm_http_opts"
    done
  fi

  # VMess-QUIC
  if [[ -n "$port_vm_quic" ]]; then
    use_client_cert "vmess-quic-sb"
    local servers_list=$(resolve_servers "$port_vm_quic" "$tls_sni")
    for s_info in $servers_list; do
      local s_type=$(echo "$s_info" | cut -d'|' -f1)
      local s_addr=$(echo "$s_info" | cut -d'|' -f2)
      local ip_tag="IPV4"
      if [[ "$s_type" == "v6" || "$s_addr" =~ : ]]; then ip_tag="IPV6"; fi
      local suffix="-$hostname-$ip_tag"
      local node_sni="$tls_sni"
      [[ "$link_cert_type" == "ip" ]] && node_sni="$s_addr"
      local vm_quic_extra=$(jq -n --arg uuid "$uuid_vm_quic" --arg sni "$node_sni" --argjson is_self "$is_self_signed" --arg cert "$cert_content" \
        '{uuid: $uuid, security: "auto", packet_encoding: "packetaddr", transport: {type: "quic"}, tls: ({enabled: true, server_name: $sni, insecure: false, alpn: ["h3"]} + (if $is_self and ($cert | length) > 0 then {certificate: [$cert]} else {} end))}')
      add_sb_outbound "vmess-quic${suffix}" "vmess" "$s_addr" "$port_vm_quic" "$vm_quic_extra"
      local cl_vm_quic_opts="  uuid: $uuid_vm_quic
  alterId: 0
  cipher: auto
  network: quic
  tls: true
  servername: $node_sni
$cl_tls_common"
      add_clash_proxy "vmess-quic${suffix}" "vmess" "$s_addr" "$port_vm_quic" "$cl_vm_quic_opts"
    done
  fi

  # VMess-H2-TLS
  if [[ -n "$port_vm_h2_tls" ]]; then
    use_client_cert "vmess-h2-tls-sb"
    local servers_list=$(resolve_servers "$cl_p_vm_h2" "$tls_sni")
    for s_info in $servers_list; do
      local s_type=$(echo "$s_info" | cut -d'|' -f1)
      local s_addr=$(echo "$s_info" | cut -d'|' -f2)
      local ip_tag="IPV4"
      if [[ "$s_type" == "v6" || "$s_addr" =~ : ]]; then ip_tag="IPV6"; fi
      local suffix="-$hostname-$ip_tag"
      local vm_h2_extra=$(jq -n --arg uuid "$uuid_vm_h2_tls" --arg path "$path_vm_h2_tls" --arg sni "$tls_sni" --argjson is_self "$is_self_signed" --arg cert "$cert_content" \
        '{uuid: $uuid, security: "auto", packet_encoding: "packetaddr", transport: {type: "http", host: [$sni], path: $path}, tls: ({enabled: true, server_name: $sni, insecure: false} + (if $is_self and ($cert | length) > 0 then {certificate: [$cert]} else {} end))}')
      add_sb_outbound "vmess-h2-tls${suffix}" "vmess" "$s_addr" "$cl_p_vm_h2" "$vm_h2_extra"
      local cl_vm_h2_opts="  uuid: $uuid_vm_h2_tls
  alterId: 0
  cipher: auto
  network: h2
  tls: true
  servername: $tls_sni
$cl_tls_caddy
  h2-opts:
    host:
      - $tls_sni
    path: /$path_vm_h2_tls"
      add_clash_proxy "vmess-h2-tls${suffix}" "vmess" "$s_addr" "$cl_p_vm_h2" "$cl_vm_h2_opts"
    done
  fi

  # VLESS-H2-TLS
  if [[ -n "$port_vl_h2_tls" ]]; then
    use_client_cert "vless-h2-tls-sb"
    local servers_list=$(resolve_servers "$cl_p_vl_h2" "$tls_sni")
    for s_info in $servers_list; do
      local s_type=$(echo "$s_info" | cut -d'|' -f1)
      local s_addr=$(echo "$s_info" | cut -d'|' -f2)
      local ip_tag="IPV4"
      if [[ "$s_type" == "v6" || "$s_addr" =~ : ]]; then ip_tag="IPV6"; fi
      local suffix="-$hostname-$ip_tag"
      local vl_h2_extra=$(jq -n --arg uuid "$uuid_vl_h2" --arg path "$path_vl_h2" --arg sni "$tls_sni" --argjson is_self "$is_self_signed" --arg cert "$cert_content" \
        '{uuid: $uuid, transport: {type: "http", host: [$sni], path: $path}, tls: ({enabled: true, server_name: $sni, insecure: false} + (if $is_self and ($cert | length) > 0 then {certificate: [$cert]} else {} end))}')
      add_sb_outbound "vless-h2-tls${suffix}" "vless" "$s_addr" "$cl_p_vl_h2" "$vl_h2_extra"
      local cl_vl_h2_opts="  uuid: $uuid_vl_h2
  network: h2
  tls: true
  servername: $tls_sni
$cl_tls_caddy
  h2-opts:
    host:
      - $tls_sni
    path: /$path_vl_h2"
      add_clash_proxy "vless-h2-tls${suffix}" "vless" "$s_addr" "$cl_p_vl_h2" "$cl_vl_h2_opts"
    done
  fi

  # Trojan-H2-TLS
  if [[ -n "$port_tr_h2_tls" ]]; then
    use_client_cert "trojan-h2-tls-sb"
    local servers_list=$(resolve_servers "$cl_p_tr_h2" "$tls_sni")
    for s_info in $servers_list; do
      local s_type=$(echo "$s_info" | cut -d'|' -f1)
      local s_addr=$(echo "$s_info" | cut -d'|' -f2)
      local ip_tag="IPV4"
      if [[ "$s_type" == "v6" || "$s_addr" =~ : ]]; then ip_tag="IPV6"; fi
      local suffix="-$hostname-$ip_tag"
      local tr_h2_extra=$(jq -n --arg password "$uuid_tr_h2_tls" --arg path "$path_tr_h2_tls" --arg sni "$tls_sni" --argjson is_self "$is_self_signed" --arg cert "$cert_content" \
        '{password: $password, transport: {type: "http", host: [$sni], path: $path}, tls: ({enabled: true, server_name: $sni, insecure: false} + (if $is_self and ($cert | length) > 0 then {certificate: [$cert]} else {} end))}')
      add_sb_outbound "trojan-h2-tls${suffix}" "trojan" "$s_addr" "$cl_p_tr_h2" "$tr_h2_extra"
      local cl_tr_h2_opts="  password: $uuid_tr_h2_tls
  network: h2
  tls: true
  servername: $tls_sni
$cl_tls_caddy
  h2-opts:
    host:
      - $tls_sni
    path: /$path_tr_h2_tls"
      add_clash_proxy "trojan-h2-tls${suffix}" "trojan" "$s_addr" "$cl_p_tr_h2" "$cl_tr_h2_opts"
    done
  fi

  # VLESS-HTTP2-REALITY
  if [[ -n "$port_vl_h2_re" ]]; then
    use_client_cert "vless-h2-reality-sb"
    local re_fp=$(get_reality_fp "vl_h2_re")
    local cl_re_kex=""
    [[ "$(get_reality_kex "vl_h2_re")" == "x25519mlkem768" ]] && cl_re_kex=$'\n    support-x25519mlkem768: true'
    local servers_list=$(resolve_servers "$port_vl_h2_re" "$server_ipcl")
    for s_info in $servers_list; do
      local s_type=$(echo "$s_info" | cut -d'|' -f1)
      local s_addr=$(echo "$s_info" | cut -d'|' -f2)
      local ip_tag="IPV4"
      if [[ "$s_type" == "v6" || "$s_addr" =~ : ]]; then ip_tag="IPV6"; fi
      local suffix="-$hostname-$ip_tag"
      local vl_h2_re_extra=$(jq -n --arg uuid "$uuid_vl_h2_re" --arg path "$path_vl_h2_re" --arg name "$vl_name" --arg pbk "$public_key" --arg sid "$short_id" --arg fp "$re_fp" \
        '{uuid: $uuid, transport: {type: "http", host: [$name], path: $path}, tls: {enabled: true, server_name: $name, utls: {enabled: true, fingerprint: $fp}, reality: {enabled: true, public_key: $pbk, short_id: $sid}}}')
      add_sb_outbound "vless-h2-reality${suffix}" "vless" "$s_addr" "$port_vl_h2_re" "$vl_h2_re_extra"
      local cl_vl_h2_re_opts="  uuid: $uuid_vl_h2_re
  network: h2
  tls: true
  servername: $vl_name
  reality-opts:
    public-key: $public_key
    short-id: $short_id$cl_re_kex
  client-fingerprint: $re_fp
  h2-opts:
    host:
      - $vl_name
    path: /$path_vl_h2_re"
      add_clash_proxy "vless-h2-reality${suffix}" "vless" "$s_addr" "$port_vl_h2_re" "$cl_vl_h2_re_opts"
    done
  fi

  # Socks
  if [[ -n "$port_socks" ]]; then
    local servers_list=$(resolve_servers "$port_socks" "$server_ipcl")
    for s_info in $servers_list; do
      local s_type=$(echo "$s_info" | cut -d'|' -f1)
      local s_addr=$(echo "$s_info" | cut -d'|' -f2)
      local suffix=""
      [[ "$server_ipcl" = "dual" ]] && suffix="-${s_type^^}"
      local socks_extra=$(jq -n --arg user "${socks_username}" --arg pass "$socks_password" \
        '{version: "5", username: $user, password: $pass}')
      add_sb_outbound "socks${suffix}" "socks" "$s_addr" "$port_socks" "$socks_extra"
      local cl_socks_opts="  username: ${socks_username}
  password: $socks_password"
      add_clash_proxy "socks${suffix}" "socks" "$s_addr" "$port_socks" "$cl_socks_opts"
    done
  fi

  # 14. Cloudflare Argo Tunnels
  local argo_path="${path_vm_ws}"
  if [[ -n "$port_vm_ws" ]]; then
    if ps -ef 2>/dev/null | grep -q '[c]loudflared.*run'; then
      local argogd=$(cat "$SBFOLDER/sbargoym.log" 2>/dev/null)
      local argo_fixed_extra=$(jq -n --arg uuid "$uuid_vm_ws" --arg host "$argogd" --arg path "$argo_path" \
        '{uuid: $uuid, security: "auto", packet_encoding: "packetaddr", transport: {type: "ws", path: $path, headers: {Host: $host}}, tls: {enabled: true, server_name: $host, insecure: false, utls: {enabled: true, fingerprint: "chrome"}}}')
      add_sb_outbound "vmess-tls-argo固定-$hostname" "vmess" "$vmadd_argo" "443" "$argo_fixed_extra"
      
      local cl_argo_fixed_opts="  uuid: $uuid_vm_ws
  alterId: 0
  cipher: auto
  network: ws
  tls: true
  servername: $argogd
  ws-opts:
    path: \"$argo_path\"
    headers:
      Host: $argogd"
      add_clash_proxy "vmess-tls-argo固定-$hostname" "vmess" "$vmadd_argo" "443" "$cl_argo_fixed_opts"
    fi
    
    if ps -ef 2>/dev/null | grep -q "[l]ocalhost:$port_vm_ws"; then
      local argo_domain=$(argo_temp_domain)
      local argo_temp_extra=$(jq -n --arg uuid "$uuid_vm_ws" --arg host "$argo_domain" --arg path "$argo_path" \
        '{uuid: $uuid, security: "auto", packet_encoding: "packetaddr", transport: {type: "ws", path: $path, headers: {Host: $host}}, tls: {enabled: true, server_name: $host, insecure: false, utls: {enabled: true, fingerprint: "chrome"}}}')
      add_sb_outbound "vmess-tls-argo临时-$hostname" "vmess" "$vmadd_argo" "443" "$argo_temp_extra"
      
      local cl_argo_temp_opts="  uuid: $uuid_vm_ws
  alterId: 0
  cipher: auto
  network: ws
  tls: true
  servername: $argo_domain
  ws-opts:
    path: \"$argo_path\"
    headers:
      Host: $argo_domain"
      add_clash_proxy "vmess-tls-argo临时-$hostname" "vmess" "$vmadd_argo" "443" "$cl_argo_temp_opts"
    fi
  fi

  # Collect all outbound tags for selectors
  local tags_array=$(echo "$outs" | jq -c '[.[].tag]')

  # Add selector and urltest outbounds
  outs=$(echo "$outs" | jq --argjson tags "$tags_array" \
    '. + [
      { "type": "selector", "tag": "proxy", "default": "auto", "outbounds": (["auto"] + $tags) },
      { "type": "urltest", "tag": "auto", "outbounds": $tags, "url": "http://www.gstatic.com/generate_204", "interval": "10m", "tolerance": 50 },
      { "type": "direct", "tag": "direct" }
    ]')

  # Write Sing-box client JSON config
  echo "$base_client_template" | jq --argjson outs "$outs" '.outbounds = $outs' > "$SBFOLDER/sbox.json"

  # 2. BASE CLASH META (MIHOMO) CONFIG GENERATOR
  clall() {
    cat <<EOF
port: 7890
allow-lan: true
mode: rule
log-level: info
unified-delay: true
dns:
  enable: true 
  listen: "0.0.0.0:1053"
  ipv6: true
  prefer-h3: false
  respect-rules: true
  use-system-hosts: false
  cache-algorithm: "arc"
  enhanced-mode: "fake-ip"
  fake-ip-range: "198.18.0.1/16"
  fake-ip-filter:
    - "+.lan"
    - "+.local"
    - "+.msftconnecttest.com"
    - "+.msftncsi.com"
    - "localhost.ptlogin2.qq.com"
    - "localhost.sec.qq.com"
    - "+.in-addr.arpa"
    - "+.ip6.arpa"
    - "time.*.com"
    - "time.*.gov"
    - "pool.ntp.org"
    - "localhost.work.weixin.qq.com"
  default-nameserver: ["223.5.5.5", "119.29.29.29"]
  nameserver:
    - "https://1.1.1.1/dns-query"
    - "https://8.8.8.8/dns-query"
  proxy-server-nameserver:
    - "https://223.5.5.5/dns-query"
    - "https://doh.pub/dns-query"
nameserver-policy:
  "geosite:cn":
     - "https://223.5.5.5/dns-query"
     - "https://doh.pub/dns-query"
EOF
  }

  # Build group lists
  local clash_group_proxies=""
  for tag in "${clash_tags[@]}"; do
    clash_group_proxies+="    - $tag\n"
  done

  # Write Clash YAML
  {
    clall
    echo -e "proxies:\n$clash_proxies"
    echo -e "proxy-groups:\n- name: 负载均衡\n  type: load-balance\n  url: https://www.gstatic.com/generate_204\n  interval: 300\n  strategy: round-robin\n  proxies:\n$clash_group_proxies"
    echo -e "- name: 自动选择\n  type: url-test\n  url: https://www.gstatic.com/generate_204\n  interval: 300\n  tolerance: 50\n  proxies:\n$clash_group_proxies"
    echo -e "- name: 🌍选择代理节点\n  type: select\n  proxies:\n    - 负载均衡\n    - 自动选择\n    - DIRECT\n$clash_group_proxies"
    echo -e "rules:\n  - GEOIP,LAN,DIRECT\n  - GEOIP,CN,DIRECT\n  - MATCH,🌍选择代理节点"
  } > "$SBFOLDER/clmi.yaml"
}

sbshare() {
  rm -rf "$SBFOLDER"/{jhdy,vl_reality,vl_ws_tls,vl_hu_tls,vm_ws_argols,vm_ws_argogd,vm_ws,vm_ws_tls,vm_hu_tls,hy2,tuic5,an,tr_tls,tr_ws_tls,tr_hu_tls,ss,vm_tcp,vm_http,vm_quic,vm_h2_tls,vl_h2_tls,tr_h2_tls,vl_h2_reality,socks}.txt
  
  local show_qr_code=false
  local show_client_config=false
  if [ -t 1 ]; then
    readp "是否需要同时在控制台输出各个节点的二维码？[Y/N] (默认不输出):" qr_choice
    if [[ "$qr_choice" =~ ^[Yy]$ ]]; then
      show_qr_code=true
    fi
    if [[ "$1" == "install" ]]; then
      show_client_config=true
      readp "是否需要同时在控制台输出 Mihomo、Sing-box 客户端 SFA/SFI/SFW 三合一配置？[Y/N] (默认输出):" client_choice
      if [[ "$client_choice" =~ ^[Nn]$ ]]; then
        show_client_config=false
      fi
    fi
  fi

  test_outbound_connectivity() {
  local tag="$1"
  local test_port="10808"
  local clean_json=$(strip_json_comments "$SBFOLDER/sb.json")
  local node=$(echo "$clean_json" | jq -r ".outbounds[] | select(.tag == \"$tag\")" 2>/dev/null)
  local is_endpoint=0
  if [ -z "$node" ] || [ "$node" = "null" ]; then
    node=$(echo "$clean_json" | jq -r ".endpoints[]? | select(.tag == \"$tag\")" 2>/dev/null)
    is_endpoint=1
  fi
  
  if [ -z "$node" ] || [ "$node" = "null" ]; then
    echo "未知 (未在配置中找到 $tag)"
    return
  fi

  local test_json=""
  if [ "$is_endpoint" = "1" ]; then
    test_json=$(jq -n \
      --argjson node "$node" \
      --arg listen "127.0.0.1" \
      --arg port "$test_port" \
      --arg tag "$tag" \
      '{
        log: { disabled: true },
        inbounds: [{ type: "mixed", listen: $listen, listen_port: ($port | tonumber), tag: "mixed-in" }],
        endpoints: [$node],
        outbounds: [{ type: "direct", tag: "direct" }],
        route: { rules: [{ outbound: $tag }] }
      }')
  else
    test_json=$(jq -n \
      --argjson node "$node" \
      --arg listen "127.0.0.1" \
      --arg port "$test_port" \
      --arg tag "$tag" \
      '{
        log: { disabled: true },
        inbounds: [{ type: "mixed", listen: $listen, listen_port: ($port | tonumber), tag: "mixed-in" }],
        outbounds: [$node, { type: "direct", tag: "direct" }],
        route: { rules: [{ outbound: $tag }] }
      }')
  fi

  echo "$test_json" > /tmp/sb_test.json
  }

  print_qr() {
    local link="$1"
    if $show_qr_code; then
      echo "二维码："
      qrencode -o - -t ANSIUTF8 "$link"
      echo
    fi
  }

  result_vl_vm_hy_tu
  resvless
  resvmess
  reshy2
  restu5
  resan
  restrojan
  resshadowsocks
  resvmess_tcp
  resvmess_http
  resvmess_quic
  resvmess_h2_tls
  resvless_h2_tls
  restrojan_h2_tls
  resvless_h2_re
  ressocks
  
  cat "$SBFOLDER/vl_reality.txt" 2>/dev/null >> "$SBFOLDER/jhdy.txt"
  cat "$SBFOLDER/vl_ws_tls.txt" 2>/dev/null >> "$SBFOLDER/jhdy.txt"
  cat "$SBFOLDER/vl_hu_tls.txt" 2>/dev/null >> "$SBFOLDER/jhdy.txt"
  cat "$SBFOLDER/vm_ws_argols.txt" 2>/dev/null >> "$SBFOLDER/jhdy.txt"
  cat "$SBFOLDER/vm_ws_argogd.txt" 2>/dev/null >> "$SBFOLDER/jhdy.txt"
  cat "$SBFOLDER/vm_ws.txt" 2>/dev/null >> "$SBFOLDER/jhdy.txt"
  cat "$SBFOLDER/vm_ws_tls.txt" 2>/dev/null >> "$SBFOLDER/jhdy.txt"
  cat "$SBFOLDER/vm_hu_tls.txt" 2>/dev/null >> "$SBFOLDER/jhdy.txt"
  cat "$SBFOLDER/hy2.txt" 2>/dev/null >> "$SBFOLDER/jhdy.txt"
  cat "$SBFOLDER/tuic5.txt" 2>/dev/null >> "$SBFOLDER/jhdy.txt"
  cat "$SBFOLDER/an.txt" 2>/dev/null >> "$SBFOLDER/jhdy.txt"
  cat "$SBFOLDER/tr_tls.txt" 2>/dev/null >> "$SBFOLDER/jhdy.txt"
  cat "$SBFOLDER/tr_ws_tls.txt" 2>/dev/null >> "$SBFOLDER/jhdy.txt"
  cat "$SBFOLDER/tr_hu_tls.txt" 2>/dev/null >> "$SBFOLDER/jhdy.txt"
  cat "$SBFOLDER/ss.txt" 2>/dev/null >> "$SBFOLDER/jhdy.txt"
  cat "$SBFOLDER/vm_tcp.txt" 2>/dev/null >> "$SBFOLDER/jhdy.txt"
  cat "$SBFOLDER/vm_http.txt" 2>/dev/null >> "$SBFOLDER/jhdy.txt"
  cat "$SBFOLDER/vm_quic.txt" 2>/dev/null >> "$SBFOLDER/jhdy.txt"
  cat "$SBFOLDER/vm_h2_tls.txt" 2>/dev/null >> "$SBFOLDER/jhdy.txt"
  cat "$SBFOLDER/vl_h2_tls.txt" 2>/dev/null >> "$SBFOLDER/jhdy.txt"
  cat "$SBFOLDER/tr_h2_tls.txt" 2>/dev/null >> "$SBFOLDER/jhdy.txt"
  cat "$SBFOLDER/vl_h2_reality.txt" 2>/dev/null >> "$SBFOLDER/jhdy.txt"
  cat "$SBFOLDER/socks.txt" 2>/dev/null >> "$SBFOLDER/jhdy.txt"
  
  v2sub=$(cat "$SBFOLDER/jhdy.txt" 2>/dev/null)
  echo "$v2sub" > "$SBFOLDER/jhsub.txt"
  echo
  white "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~"
  red "🚀【 聚合节点 】节点信息如下：" && sleep 2
  echo
  echo "分享链接"
  echo -e "${yellow}$v2sub${plain}"
  white "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~"
  echo
  sb_client

  if $show_client_config; then
    white "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~"
    red "🚀Mihomo配置文件显示如下："
    red "文件目录 $SBFOLDER/clmi.yaml ，复制自建以yaml文件格式为准" && sleep 2
    echo
    cat "$SBFOLDER/clmi.yaml"
    echo
    white "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~"
    echo
    white "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~"
    red "🚀SFA/SFI/SFW配置文件显示如下："
    red "安卓SFA、苹果SFI，win电脑官方文件包SFW请到官方Github项目自行下载，"
    red "文件目录 $SBFOLDER/sbox.json ，复制自建以json文件格式为准" && sleep 2
    echo
    cat "$SBFOLDER/sbox.json"
    echo
    white "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~"
    echo
  fi
}

clash_sb_share() {
  sbactive
  echo
  yellow "1: 刷新并查看各协议分享链接、二维码、聚合节点"
  yellow "2: 刷新并查看 Mihomo、Sing-box 客户端 SFA/SFI/SFW 三合一配置"
  yellow "0: 返回上层"
  readp "请选择【0-2】:" menu
  if [ "$menu" = "1" ]; then
    sbshare
  elif [ "$menu" = "2" ]; then
    green "请稍等……"
    sbshare > /dev/null 2>&1
    white "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~"
    red "🚀Mihomo配置文件显示如下："
    red "文件目录 $SBFOLDER/clmi.yaml ，复制自建以yaml文件格式为准" && sleep 2
    echo
    cat "$SBFOLDER/clmi.yaml"
    echo
    white "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~"
    echo
    white "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~"
    red "🚀SFA/SFI/SFW配置文件显示如下："
    red "安卓SFA、苹果SFI，win电脑官方文件包SFW请到官方Github项目自行下载，"
    red "文件目录 $SBFOLDER/sbox.json ，复制自建以json文件格式为准" && sleep 2
    echo
    cat "$SBFOLDER/sbox.json"
    echo
    white "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~"
    echo
  else
    sb
  fi
}

# --- Cloudflare Argo Tunnels ---
cloudflaredargo() {
  [ -x "$SBFOLDER/cloudflared" ] && return 0
  local cpu
  case $(uname -m) in
    aarch64) cpu=arm64;;
    x86_64) cpu=amd64;;
    *) red "不支持的架构：$(uname -m)"; return 1;;
  esac
  if curl -fL -o "$SBFOLDER/cloudflared.tmp" -# --retry 2 "https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-$cpu"; then
    chmod +x "$SBFOLDER/cloudflared.tmp" && mv -f "$SBFOLDER/cloudflared.tmp" "$SBFOLDER/cloudflared" && return 0
  fi
  rm -f "$SBFOLDER/cloudflared.tmp"
  red "cloudflared 下载失败，请检查网络后重试。"
  return 1
}

# 当前临时隧道域名。申请失败的日志里会出现 api.trycloudflare.com，需排除
argo_temp_domain() {
  grep -a -o -E '[a-zA-Z0-9.-]+\.trycloudflare\.com' "$SBFOLDER/argo.log" 2>/dev/null | grep -v '^api\.' | head -n 1
}

# --- Argo 临时隧道的守护服务 (argo-temp) ---
# 临时隧道每次启动都会换新域名，因此重启后要同时刷新分享链接与订阅文件
argo_temp_script() {
  cat <<EOF
#!/bin/bash
# 由 Sing-Box 脚本自动生成，请勿手动修改
base="$SBFOLDER" port="$1" sb="$SCRIPT_SHORTCUT"
EOF
  cat <<'EOF'
log="$base/argo.log" last="$base/argo_temp_domain"
tunnel="$base/cloudflared tunnel --url http://localhost:$port"
export TERM="${TERM:-dumb}"
trap 'kill $(jobs -p) 2>/dev/null; wait; exit 0' TERM INT
pause() { sleep "$1" & wait $!; }

# 旧版脚本启动的隧道仍在运行时先不接手，避免现有域名立即失效
while pgrep -f "$tunnel " >/dev/null; do pause 10; done

: > "$log"
$tunnel --edge-ip-version auto --no-autoupdate --protocol http2 >> "$log" 2>&1 &
pid=$!
domain=""
for ((i = 0; i < 30; i++)); do
  domain=$(grep -a -o -E '[a-zA-Z0-9.-]+\.trycloudflare\.com' "$log" | grep -v '^api\.' | head -n 1)
  [ -n "$domain" ] && break
  kill -0 $pid 2>/dev/null || break
  pause 2
done
if [ -z "$domain" ]; then
  # 申请过于频繁会被 Cloudflare 限流，多等一会再重试
  grep -q '429' "$log" && pause 120
  kill $pid 2>/dev/null
  exit 1
fi

if [ -f "$last" ] && [ "$(cat "$last")" != "$domain" ]; then
  echo "临时域名已变更为 $domain，正在刷新分享链接与订阅文件"
  printf '9\n1\n' | timeout 180 bash "$sb" >/dev/null 2>&1 &
  wait $!
fi
echo "$domain" > "$last"

# 进程退出，或 Cloudflare 连续 5 分钟返回 530 (隧道已失效) 时退出，由服务管理器重新拉起
bad=0
while kill -0 $pid 2>/dev/null; do
  sleep 60 &
  wait -n $pid $!
  kill -0 $pid 2>/dev/null || break
  if [ "$(curl -sm10 -o /dev/null -w '%{http_code}' "https://$domain/")" = 530 ]; then
    bad=$((bad + 1))
  else
    bad=0
  fi
  [ $bad -ge 5 ] && echo "隧道已失效，重新申请" && break
done
kill $(jobs -p) 2>/dev/null
exit 1
EOF
}

argo_temp_installed() {
  [ -f /etc/systemd/system/argo-temp.service ] || [ -f /etc/init.d/argo-temp ]
}

# 用法: install_argo_temp <vmess-ws 监听端口>
install_argo_temp() {
  local script="$SBFOLDER/argo_temp.sh"
  argo_temp_script "$1" > "$script"
  chmod 700 "$script"
  if command -v apk >/dev/null 2>&1; then
    cat > /etc/init.d/argo-temp <<EOF
#!/sbin/openrc-run
description="Argo temporary tunnel"
supervisor=supervise-daemon
command="/bin/bash"
command_args="$script"
respawn_delay=15
respawn_max=0
depend() {
  need net
}
EOF
    chmod +x /etc/init.d/argo-temp
    rc-update add argo-temp default >/dev/null 2>&1
    rc-service argo-temp restart >/dev/null 2>&1
  else
    cat > /etc/systemd/system/argo-temp.service <<EOF
[Unit]
Description=Argo temporary tunnel
Wants=network-online.target
After=network-online.target sing-box.service
StartLimitIntervalSec=0
[Service]
ExecStart=/bin/bash $script
Restart=always
RestartSec=15
TimeoutStopSec=10
[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
    systemctl enable argo-temp >/dev/null 2>&1
    systemctl restart argo-temp
  fi
}

# 移除旧版脚本写入的开机启动项
remove_legacy_argo_autostart() {
  if crontab -l 2>/dev/null | grep -q 'url http'; then
    crontab -l 2>/dev/null | sed '/url http/d' | crontab - >/dev/null 2>&1
  fi
  rm -f /etc/local.d/alpineargo.start
}

remove_argo_temp() {
  if [ -f /etc/systemd/system/argo-temp.service ]; then
    systemctl disable --now argo-temp >/dev/null 2>&1
    rm -f /etc/systemd/system/argo-temp.service
    systemctl daemon-reload
    systemctl reset-failed argo-temp >/dev/null 2>&1
  fi
  if [ -f /etc/init.d/argo-temp ]; then
    rc-service argo-temp stop >/dev/null 2>&1
    rc-update del argo-temp default >/dev/null 2>&1
    rm -f /etc/init.d/argo-temp
  fi
  remove_legacy_argo_autostart
  pkill -f "$SBFOLDER/cloudflared tunnel --url http://localhost:" 2>/dev/null
  rm -f "$SBFOLDER/argo_temp.sh" "$SBFOLDER/argo_temp_domain" "$SBFOLDER/vm_ws_argols.txt"
}

# 打开脚本时调用：把旧版临时隧道转为守护服务，并在监听端口或守护脚本变更后更新服务
sync_argo_temp() {
  local legacy="" clean_json port
  if ! argo_temp_installed; then
    crontab -l 2>/dev/null | grep -q 'cloudflared tunnel --url http' && legacy=1
    [ -f /etc/local.d/alpineargo.start ] && legacy=1
    pgrep -f "$SBFOLDER/cloudflared tunnel --url http://localhost:" >/dev/null 2>&1 && legacy=1
    [ -z "$legacy" ] && return
  fi
  clean_json=$(strip_json_comments "$SBFOLDER/sb.json")
  jq -e '.inbounds | type == "array"' <<< "$clean_json" >/dev/null 2>&1 || return
  port=$(jq -r '.inbounds[] | select(.tag == "vmess-ws-sb") | .listen_port // empty' <<< "$clean_json")
  if [ -z "$port" ]; then
    remove_argo_temp
  elif [ -n "$legacy" ]; then
    [ -x "$SBFOLDER/cloudflared" ] || return
    green "正在将 Argo 临时隧道转为守护服务..."
    argo_temp_domain > "$SBFOLDER/argo_temp_domain"
    remove_legacy_argo_autostart
    install_argo_temp "$port"
  elif ! argo_temp_script "$port" | cmp -s - "$SBFOLDER/argo_temp.sh"; then
    green "正在更新 Argo 临时隧道服务..."
    install_argo_temp "$port"
  fi
}

cfargo_ym() {
  local clean_json=$(strip_json_comments "$SBFOLDER/sb.json")
  local vm_inbound=$(echo "$clean_json" | jq -r '.inbounds[] | select(.type == "vmess") // empty')
  if [[ -z "$vm_inbound" ]]; then
    yellow "因未安装 VMess 协议，无法开启 Argo 隧道！" && sleep 2 && changeserv
    return
  fi
  local vm_no_tls=$(echo "$clean_json" | jq -r ' (.inbounds[] | select(.tag == "vmess-ws-sb") | .listen_port) // empty')
  if [[ -n "$vm_no_tls" ]]; then
    echo
    yellow "1: 添加或者删除 Argo 临时隧道"
    yellow "2: 添加或者删除 Argo 固定隧道"
    yellow "0: 返回上层"
    readp "请选择【0-2】:" menu
    if [ "$menu" = "1" ]; then
      cfargo
    elif [ "$menu" = "2" ]; then
      cfargoym
    else
      changeserv
    fi
  else
    yellow "因vmess开启了tls，Argo隧道功能不可用" && sleep 2
  fi
}

cfargoym() {
  echo
  if [[ -f "$SBFOLDER/sbargotoken.log" && -f "$SBFOLDER/sbargoym.log" ]]; then
    green "当前Argo固定隧道域名：$(cat "$SBFOLDER/sbargoym.log" 2>/dev/null)"
    green "当前Argo固定隧道Token：$(cat "$SBFOLDER/sbargotoken.log" 2>/dev/null)"
  fi
  echo
  green "请进入Cloudflare官网 --- Zero Trust --- 网络 --- 连接器，创建固定隧道"
  yellow "1: 重置/设置 Argo 固定隧道域名"
  yellow "2: 停止 Argo 固定隧道"
  yellow "0: 返回上层"
  readp "请选择【0-2】:" menu
  if [ "$menu" = "1" ]; then
    cloudflaredargo || return
    readp "输入Argo固定隧道Token: " argotoken
    readp "输入Argo固定隧道域名: " argoym
    pid=$(ps -ef 2>/dev/null | awk '/[c]loudflared.*run/ {print $2}')
    [ -n "$pid" ] && kill -9 "$pid" >/dev/null 2>&1
    echo
    if [[ -n "${argotoken}" && -n "${argoym}" ]]; then
      if pidof systemd >/dev/null 2>&1; then
        cat > /etc/systemd/system/argo.service <<EOF
[Unit]
Description=argo service
After=network.target
[Service]
Type=simple
NoNewPrivileges=yes
TimeoutStartSec=0
ExecStart=$SBFOLDER/cloudflared tunnel --no-autoupdate --edge-ip-version auto --protocol http2 run --token "${argotoken}"
Restart=on-failure
RestartSec=5s
[Install]
WantedBy=multi-user.target
EOF
        systemctl daemon-reload >/dev/null 2>&1
        systemctl enable argo >/dev/null 2>&1
        systemctl start argo >/dev/null 2>&1
      elif command -v rc-service >/dev/null 2>&1; then
        write_argo_openrc "$argotoken"
        rc-update add argo default >/dev/null 2>&1
        rc-service argo restart >/dev/null 2>&1
      fi
    fi
    echo "${argoym}" > "$SBFOLDER/sbargoym.log"
    echo "${argotoken}" > "$SBFOLDER/sbargotoken.log"
    argo=$(cat "$SBFOLDER/sbargoym.log" 2>/dev/null)
    sbshare > /dev/null 2>&1
    blue "Argo固定隧道设置完成，固定域名：$argo"
  elif [ "$menu" = "2" ]; then
    if pidof systemd >/dev/null 2>&1; then
      systemctl stop argo >/dev/null 2>&1
      systemctl disable argo >/dev/null 2>&1
      rm -rf /etc/systemd/system/argo.service
    elif command -v rc-service >/dev/null 2>&1; then
      rc-service argo stop >/dev/null 2>&1
      rc-update del argo default >/dev/null 2>&1
      rm -rf /etc/init.d/argo
    fi
    rm -rf "$SBFOLDER/vm_ws_argogd.txt"
    sbshare > /dev/null 2>&1
    green "Argo固定隧道已停止"
  else
    cfargo_ym
  fi
}

cfargo() {
  echo
  yellow "1: 重置 Argo 临时隧道域名"
  yellow "2: 停止 Argo 临时隧道"
  yellow "0: 返回上层"
  readp "请选择【0-2】:" menu
  local clean_json=$(strip_json_comments "$SBFOLDER/sb.json")
  local vm_listen_port=$(echo "$clean_json" | jq -r ' (.inbounds[] | select(.tag == "vmess-ws-sb") | .listen_port) // empty')
  if [ "$menu" = "1" ]; then
    if [ -z "$vm_listen_port" ]; then
      red "未找到 VMess-WS 协议，无法使用 Argo 临时隧道。" && sleep 2
      return
    fi
    green "请稍等……"
    cloudflaredargo || return
    remove_argo_temp
    : > "$SBFOLDER/argo.log"
    install_argo_temp "$vm_listen_port"
    local argo_url=""
    local count=0
    while [ $count -lt 15 ]; do
      sleep 2
      argo_url=$(argo_temp_domain)
      if [[ -n "$argo_url" ]]; then
        break
      fi
      count=$((count + 1))
    done

    local verified=false
    if [[ -n "$argo_url" ]]; then
      local vcount=0
      while [ $vcount -lt 5 ]; do
        if [[ -n $(curl -sL "https://$argo_url/" -I 2>/dev/null | awk 'NR==1 && /404|400|503|200|502/') ]]; then
          verified=true
          break
        fi
        sleep 2
        vcount=$((vcount + 1))
      done
    fi

    if [ "$verified" = "true" ]; then
      argo=$argo_url
      sbshare > /dev/null 2>&1
      blue "Argo临时隧道申请成功，域名验证有效：$argo" && sleep 2
    else
      # 域名稍后才申请到时，由守护服务刷新分享链接
      [ -z "$argo_url" ] && echo none > "$SBFOLDER/argo_temp_domain"
      [ -n "$argo_url" ] && sbshare > /dev/null 2>&1
      yellow "Argo临时域名验证暂不可用，隧道会在后台继续尝试，请稍后用主菜单 9 查看"
    fi
  elif [ "$menu" = "2" ]; then
    remove_argo_temp
    sbshare > /dev/null 2>&1
    green "Argo临时隧道已停止"
  else
    cfargo_ym
  fi
}

# --- Main Display Items Configuration ---
load_display_settings() {
  SHOW_VER_INFO=1
  SHOW_VPS_INFO=1
  SHOW_OUTBOUND_INFO=1
  SHOW_PROTO_INFO=1
  SHOW_ROUTE_INFO=1
  if [[ -f "$SBFOLDER/main_display.conf" ]]; then
    while IFS='=' read -r key val; do
      val=$(echo "$val" | tr -d '\r' | xargs)
      case "$key" in
        SHOW_VER_INFO) SHOW_VER_INFO="$val" ;;
        SHOW_VPS_INFO) SHOW_VPS_INFO="$val" ;;
        SHOW_OUTBOUND_INFO) SHOW_OUTBOUND_INFO="$val" ;;
        SHOW_PROTO_INFO) SHOW_PROTO_INFO="$val" ;;
        SHOW_ROUTE_INFO) SHOW_ROUTE_INFO="$val" ;;
      esac
    done < "$SBFOLDER/main_display.conf"
  fi
}

save_display_settings() {
  mkdir -p "$SBFOLDER"
  cat << EOF | tr -d '\r' > "$SBFOLDER/main_display.conf"
SHOW_VER_INFO=$SHOW_VER_INFO
SHOW_VPS_INFO=$SHOW_VPS_INFO
SHOW_OUTBOUND_INFO=$SHOW_OUTBOUND_INFO
SHOW_PROTO_INFO=$SHOW_PROTO_INFO
SHOW_ROUTE_INFO=$SHOW_ROUTE_INFO
EOF
}

set_main_display() {
  load_display_settings
  while true; do
    clear
    green "========================================================"
    green "            主界面信息显示开关设置                      "
    green "========================================================"
    white "（说明：关闭不需要的信息板块可大幅提高主界面的启动速度）"
    echo
    local s1=$([[ "$SHOW_VER_INFO" == "1" ]] && echo -e "${green}【已开启】${plain}" || echo -e "${red}【已关闭】${plain}")
    local s2=$([[ "$SHOW_VPS_INFO" == "1" ]] && echo -e "${green}【已开启】${plain}" || echo -e "${red}【已关闭】${plain}")
    local s3=$([[ "$SHOW_OUTBOUND_INFO" == "1" ]] && echo -e "${green}【已开启】${plain}" || echo -e "${red}【已关闭】${plain}")
    local s4=$([[ "$SHOW_PROTO_INFO" == "1" ]] && echo -e "${green}【已开启】${plain}" || echo -e "${red}【已关闭】${plain}")
    local s5=$([[ "$SHOW_ROUTE_INFO" == "1" ]] && echo -e "${green}【已开启】${plain}" || echo -e "${red}【已关闭】${plain}")

    echo -e "1：Sing-Box 脚本/内核版本信息         $s1"
    echo -e "2：VPS状态信息（系统/IP/地区等）      $s2 ${yellow}(关闭后仍显示Sing-Box运行状态)${plain}"
    echo -e "3：出栈配置信息                       $s3"
    echo -e "4：协议配置信息                       $s4"
    echo -e "5：分流配置信息                       $s5"
    white "--------------------------------------------------------"
    green "6：一键全部开启"
    yellow "7：一键全部关闭"
    green "0：返回上层"
    echo
    readp "请选择【0-7】:" choice
    case "$choice" in
      1)
        [[ "$SHOW_VER_INFO" == "1" ]] && SHOW_VER_INFO=0 || SHOW_VER_INFO=1
        save_display_settings
        ;;
      2)
        [[ "$SHOW_VPS_INFO" == "1" ]] && SHOW_VPS_INFO=0 || SHOW_VPS_INFO=1
        save_display_settings
        ;;
      3)
        [[ "$SHOW_OUTBOUND_INFO" == "1" ]] && SHOW_OUTBOUND_INFO=0 || SHOW_OUTBOUND_INFO=1
        save_display_settings
        ;;
      4)
        [[ "$SHOW_PROTO_INFO" == "1" ]] && SHOW_PROTO_INFO=0 || SHOW_PROTO_INFO=1
        save_display_settings
        ;;
      5)
        [[ "$SHOW_ROUTE_INFO" == "1" ]] && SHOW_ROUTE_INFO=0 || SHOW_ROUTE_INFO=1
        save_display_settings
        ;;
      6)
        SHOW_VER_INFO=1
        SHOW_VPS_INFO=1
        SHOW_OUTBOUND_INFO=1
        SHOW_PROTO_INFO=1
        SHOW_ROUTE_INFO=1
        save_display_settings
        ;;
      7)
        SHOW_VER_INFO=0
        SHOW_VPS_INFO=0
        SHOW_OUTBOUND_INFO=0
        SHOW_PROTO_INFO=0
        SHOW_ROUTE_INFO=0
        save_display_settings
        ;;
      0)
        changeserv
        break
        ;;
      *)
        ;;
    esac
  done
}

# --- Settings & Customizations Menu ---
changeserv() {
  sbactive
  echo
  green "Sing-box配置变更选择如下:"
  readp "1：管理协议与证书（域名伪装/Acme证书/TLS开关）\n2：设置 Cloudflare Argo 隧道（临时/固定隧道）\n3：切换 IPv4 / IPv6 代理出站优先级\n4：管理 WARP WireGuard 出站（更换账户/对端 IP Endpoint）\n5：设置 VMess 节点 CDN 优选地址\n6：设置主界面信息显示开关（可提高主界面加载速度）\n0：返回上层\n请选择【0-6】:" menu
  case "$menu" in
    1) changeym ;;
    2) cfargo_ym ;;
    3) changeip ;;
    4) changewg ;;
    5) vmesscfadd ;;
    6) set_main_display ;;
    *) sb ;;
  esac
}

# --- Port Query Helper ---
allports() {
  local clean_json=$(strip_json_comments "$SBFOLDER/sb.json")
  
  query_inbound_val() {
    local type="$1"
    local query="$2"
    echo "$clean_json" | jq -r ".inbounds[] | select(.type == \"$type\") | $query // empty" 2>/dev/null | head -n 1
  }

  vl_port=$(query_inbound_val "vless" ".listen_port")
  vm_port=$(query_inbound_val "vmess" ".listen_port")
  hy2_port=$(query_inbound_val "hysteria2" ".listen_port")
  tu5_port=$(query_inbound_val "tuic" ".listen_port")
  an_port=$(query_inbound_val "anytls" ".listen_port")

  hy2_ports=$(iptables -t nat -nL --line 2>/dev/null | grep -w "$hy2_port" | awk '{print $8}' | sed 's/dpts://; s/dpt://' | tr '\n' ',' | sed 's/,$//')
  tu5_ports=$(iptables -t nat -nL --line 2>/dev/null | grep -w "$tu5_port" | awk '{print $8}' | sed 's/dpts://; s/dpt://' | tr '\n' ',' | sed 's/,$//')
  [[ -n $hy2_ports ]] && hy2zfport="$hy2_ports" || hy2zfport="未添加"
  [[ -n $tu5_ports ]] && tu5zfport="$tu5_ports" || tu5zfport="未添加"
}

# --- Port Management (Main changeport function) ---
changeport() {
  sbactive
  result_vl_vm_hy_tu
  
  fports() {
    readp "\n请输入转发的端口范围 (1000-65535范围内，格式为 小数字:大数字)：" rangeport
    if [[ $rangeport =~ ^([1-9][0-9]{3,4}:[1-9][0-9]{3,4})$ ]]; then
      b=${rangeport%%:*}
      c=${rangeport##*:}
      if [[ $b -ge 1000 && $b -le 65535 && $c -ge 1000 && $c -le 65535 && $b -lt $c ]]; then
        iptables -t nat -A PREROUTING -p udp --dport $rangeport -j DNAT --to-destination :$port
        ip6tables -t nat -A PREROUTING -p udp --dport $rangeport -j DNAT --to-destination :$port
        netfilter-persistent save >/dev/null 2>&1
        service iptables save >/dev/null 2>&1
        blue "已确认转发的端口范围：$rangeport"
      else
        red "输入的端口范围不在有效范围内" && fports
      fi
    else
      red "输入格式不正确。格式为 小数字:大数字" && fports
    fi
    echo
  }
  
  fport() {
    readp "\n请输入一个转发的端口 (1000-65535范围内)：" onlyport
    if [[ $onlyport -ge 1000 && $onlyport -le 65535 ]]; then
      iptables -t nat -A PREROUTING -p udp --dport $onlyport -j DNAT --to-destination :$port
      ip6tables -t nat -A PREROUTING -p udp --dport $onlyport -j DNAT --to-destination :$port
      netfilter-persistent save >/dev/null 2>&1
      service iptables save >/dev/null 2>&1
      blue "已确认转发的端口：$onlyport"
    else
      blue "输入的端口不在有效范围内" && fport
    fi
    echo
  }
  
  hy2deports() {
    result_vl_vm_hy_tu
    hy2_ports=$(echo "$hy2_ports" | sed 's/,/,/g')
    IFS=',' read -ra ports <<< "$hy2_ports"
    for port in "${ports[@]}"; do
      iptables -t nat -D PREROUTING -p udp --dport $port -j DNAT --to-destination :$port_hy2
      ip6tables -t nat -D PREROUTING -p udp --dport $port -j DNAT --to-destination :$port_hy2
    done
    netfilter-persistent save >/dev/null 2>&1
    service iptables save >/dev/null 2>&1
  }
  
  tu5deports() {
    result_vl_vm_hy_tu
    tu5_ports=$(echo "$tu5_ports" | sed 's/,/,/g')
    IFS=',' read -ra ports <<< "$tu5_ports"
    for port in "${ports[@]}"; do
      iptables -t nat -D PREROUTING -p udp --dport $port -j DNAT --to-destination :$port_tu
      ip6tables -t nat -D PREROUTING -p udp --dport $port -j DNAT --to-destination :$port_tu
    done
    netfilter-persistent save >/dev/null 2>&1
    service iptables save >/dev/null 2>&1
  }

  update_inbound_port() {
    local tag="$1"
    local new_port="$2"
    for file in $SBFILES; do
      [ -f "$file" ] && jq --arg tag "$tag" --argjson p "$new_port" ' (.inbounds[] | select(.tag == $tag)).listen_port = $p' "$file" > /tmp/tmp.json && mv /tmp/tmp.json "$file"
    done
  }

  prompt_new_port() {
    local proto_name="$1"
    local current_p="$2"
    local input_port
    while true; do
      readp "\n请输入 ${proto_name} 新端口 [1-65535] (当前为 ${current_p}，直接回车随机分配)：" input_port
      if [[ -z "$input_port" ]]; then
        input_port=$(shuf -i 1000-65535 -n 1)
        break
      elif [[ "$input_port" =~ ^[0-9]+$ && "$input_port" -ge 1 && "$input_port" -le 65535 ]]; then
        break
      else
        red "请输入正确的端口！"
      fi
    done
    echo "$input_port"
  }

  green "更改端口选项："
  echo
  [[ -n "$port_vl_re" ]] && green " 1：VLESS-Reality协议 ${yellow}端口:$port_vl_re${plain}"
  [[ -n "$port_vl_ws_tls" ]] && green " 2：VLESS-WS-TLS协议 ${yellow}端口:$port_vl_ws_tls${plain}"
  [[ -n "$port_vl_hu_tls" ]] && green " 3：VLESS-HTTPUpgrade-TLS协议 ${yellow}端口:$port_vl_hu_tls${plain}"
  [[ -n "$port_vl_h2_tls" ]] && green " 4：VLESS-H2-TLS协议 ${yellow}端口:$port_vl_h2_tls${plain}"
  [[ -n "$port_vl_h2_re" ]] && green " 5：VLESS-HTTP2-REALITY协议 ${yellow}端口:$port_vl_h2_re${plain}"
  [[ -n "$port_vm_ws" ]] && green " 6：VMess-WS协议 ${yellow}端口:$port_vm_ws${plain}"
  [[ -n "$port_vm_ws_tls" ]] && green " 7：VMess-WS-TLS协议 ${yellow}端口:$port_vm_ws_tls${plain}"
  [[ -n "$port_vm_hu_tls" ]] && green " 8：VMess-HTTPUpgrade-TLS协议 ${yellow}端口:$port_vm_hu_tls${plain}"
  [[ -n "$port_vm_tcp" ]] && green " 9：VMess-TCP协议 ${yellow}端口:$port_vm_tcp${plain}"
  [[ -n "$port_vm_http" ]] && green "10：VMess-HTTP协议 ${yellow}端口:$port_vm_http${plain}"
  [[ -n "$port_vm_quic" ]] && green "11：VMess-QUIC协议 ${yellow}端口:$port_vm_quic${plain}"
  [[ -n "$port_vm_h2_tls" ]] && green "12：VMess-H2-TLS协议 ${yellow}端口:$port_vm_h2_tls${plain}"
  [[ -n "$port_tr_tls" ]] && green "13：Trojan-TLS协议 ${yellow}端口:$port_tr_tls${plain}"
  [[ -n "$port_tr_ws_tls" ]] && green "14：Trojan-WS-TLS协议 ${yellow}端口:$port_tr_ws_tls${plain}"
  [[ -n "$port_tr_hu_tls" ]] && green "15：Trojan-HTTPUpgrade-TLS协议 ${yellow}端口:$port_tr_hu_tls${plain}"
  [[ -n "$port_tr_h2_tls" ]] && green "16：Trojan-H2-TLS协议 ${yellow}端口:$port_tr_h2_tls${plain}"
  [[ -n "$port_ss" ]] && green "17：Shadowsocks协议 ${yellow}端口:$port_ss${plain}"
  [[ -n "$port_hy2" ]] && green "18：Hysteria 2协议 ${yellow}端口:$port_hy2  转发多端口: $hy2zfport${plain}"
  [[ -n "$port_tu" ]] && green "19：Tuic-v5协议 ${yellow}端口:$port_tu  转发多端口: $tu5zfport${plain}"
  if [[ -n "$port_an" ]]; then
    green "20：AnyTLS协议 ${yellow}端口:$port_an${plain}"
  fi
  [[ -n "$port_socks" ]] && green "21：Socks协议 ${yellow}端口:$port_socks${plain}"
  green " 0：返回上层"
  readp "请选择要变更端口的协议：" menu
  
  case "$menu" in
    1)
      [[ -z "$port_vl_re" ]] && red "协议未安装！" && sleep 2 && changeport && return
      local p=$(prompt_new_port "VLESS-Reality" "$port_vl_re")
      update_inbound_port "vless-reality-sb" "$p"
      restartsb && sbshare > /dev/null 2>&1
      blue "VLESS-Reality端口已变更为 $p"
      ;;
    2)
      [[ -z "$port_vl_ws_tls" ]] && red "协议未安装！" && sleep 2 && changeport && return
      local p=$(prompt_new_port "VLESS-WS-TLS" "$port_vl_ws_tls")
      update_inbound_port "vless-ws-tls-sb" "$p"
      restartsb && sbshare > /dev/null 2>&1
      blue "VLESS-WS-TLS端口已变更为 $p"
      ;;
    3)
      [[ -z "$port_vl_hu_tls" ]] && red "协议未安装！" && sleep 2 && changeport && return
      local p=$(prompt_new_port "VLESS-HTTPUpgrade-TLS" "$port_vl_hu_tls")
      update_inbound_port "vless-hu-tls-sb" "$p"
      restartsb && sbshare > /dev/null 2>&1
      blue "VLESS-HTTPUpgrade-TLS端口已变更为 $p"
      ;;
    4)
      [[ -z "$port_vl_h2_tls" ]] && red "协议未安装！" && sleep 2 && changeport && return
      local p=$(prompt_new_port "VLESS-H2-TLS" "$port_vl_h2_tls")
      update_inbound_port "vless-h2-tls-sb" "$p"
      restartsb && sbshare > /dev/null 2>&1
      blue "VLESS-H2-TLS端口已变更为 $p"
      ;;
    5)
      [[ -z "$port_vl_h2_re" ]] && red "协议未安装！" && sleep 2 && changeport && return
      local p=$(prompt_new_port "VLESS-HTTP2-REALITY" "$port_vl_h2_re")
      update_inbound_port "vless-h2-reality-sb" "$p"
      restartsb && sbshare > /dev/null 2>&1
      blue "VLESS-HTTP2-REALITY端口已变更为 $p"
      ;;
    6)
      [[ -z "$port_vm_ws" ]] && red "协议未安装！" && sleep 2 && changeport && return
      local p=$(prompt_new_port "VMess-WS" "$port_vm_ws")
      update_inbound_port "vmess-ws-sb" "$p"
      restartsb && sbshare > /dev/null 2>&1
      blue "VMess-WS端口已变更为 $p"
      blue "切记：如果Argo使用中，临时隧道必须重置，固定隧道的CF设置界面端口必须修改为$p"
      ;;
    7)
      [[ -z "$port_vm_ws_tls" ]] && red "协议未安装！" && sleep 2 && changeport && return
      local p=$(prompt_new_port "VMess-WS-TLS" "$port_vm_ws_tls")
      update_inbound_port "vmess-ws-tls-sb" "$p"
      restartsb && sbshare > /dev/null 2>&1
      blue "VMess-WS-TLS端口已变更为 $p"
      ;;
    8)
      [[ -z "$port_vm_hu_tls" ]] && red "协议未安装！" && sleep 2 && changeport && return
      local p=$(prompt_new_port "VMess-HTTPUpgrade-TLS" "$port_vm_hu_tls")
      update_inbound_port "vmess-hu-tls-sb" "$p"
      restartsb && sbshare > /dev/null 2>&1
      blue "VMess-HTTPUpgrade-TLS端口已变更为 $p"
      ;;
    9)
      [[ -z "$port_vm_tcp" ]] && red "协议未安装！" && sleep 2 && changeport && return
      local p=$(prompt_new_port "VMess-TCP" "$port_vm_tcp")
      update_inbound_port "vmess-tcp-sb" "$p"
      restartsb && sbshare > /dev/null 2>&1
      blue "VMess-TCP端口已变更为 $p"
      ;;
    10)
      [[ -z "$port_vm_http" ]] && red "协议未安装！" && sleep 2 && changeport && return
      local p=$(prompt_new_port "VMess-HTTP" "$port_vm_http")
      update_inbound_port "vmess-http-sb" "$p"
      restartsb && sbshare > /dev/null 2>&1
      blue "VMess-HTTP端口已变更为 $p"
      ;;
    11)
      [[ -z "$port_vm_quic" ]] && red "协议未安装！" && sleep 2 && changeport && return
      local p=$(prompt_new_port "VMess-QUIC" "$port_vm_quic")
      update_inbound_port "vmess-quic-sb" "$p"
      restartsb && sbshare > /dev/null 2>&1
      blue "VMess-QUIC端口已变更为 $p"
      ;;
    12)
      [[ -z "$port_vm_h2_tls" ]] && red "协议未安装！" && sleep 2 && changeport && return
      local p=$(prompt_new_port "VMess-H2-TLS" "$port_vm_h2_tls")
      update_inbound_port "vmess-h2-tls-sb" "$p"
      restartsb && sbshare > /dev/null 2>&1
      blue "VMess-H2-TLS端口已变更为 $p"
      ;;
    13)
      [[ -z "$port_tr_tls" ]] && red "协议未安装！" && sleep 2 && changeport && return
      local p=$(prompt_new_port "Trojan-TLS" "$port_tr_tls")
      update_inbound_port "trojan-tls-sb" "$p"
      restartsb && sbshare > /dev/null 2>&1
      blue "Trojan-TLS端口已变更为 $p"
      ;;
    14)
      [[ -z "$port_tr_ws_tls" ]] && red "协议未安装！" && sleep 2 && changeport && return
      local p=$(prompt_new_port "Trojan-WS-TLS" "$port_tr_ws_tls")
      update_inbound_port "trojan-ws-tls-sb" "$p"
      restartsb && sbshare > /dev/null 2>&1
      blue "Trojan-WS-TLS端口已变更为 $p"
      ;;
    15)
      [[ -z "$port_tr_hu_tls" ]] && red "协议未安装！" && sleep 2 && changeport && return
      local p=$(prompt_new_port "Trojan-HTTPUpgrade-TLS" "$port_tr_hu_tls")
      update_inbound_port "trojan-hu-tls-sb" "$p"
      restartsb && sbshare > /dev/null 2>&1
      blue "Trojan-HTTPUpgrade-TLS端口已变更为 $p"
      ;;
    16)
      [[ -z "$port_tr_h2_tls" ]] && red "协议未安装！" && sleep 2 && changeport && return
      local p=$(prompt_new_port "Trojan-H2-TLS" "$port_tr_h2_tls")
      update_inbound_port "trojan-h2-tls-sb" "$p"
      restartsb && sbshare > /dev/null 2>&1
      blue "Trojan-H2-TLS端口已变更为 $p"
      ;;
    17)
      [[ -z "$port_ss" ]] && red "协议未安装！" && sleep 2 && changeport && return
      local p=$(prompt_new_port "Shadowsocks" "$port_ss")
      update_inbound_port "shadowsocks-sb" "$p"
      restartsb && sbshare > /dev/null 2>&1
      blue "Shadowsocks端口已变更为 $p"
      ;;
    18)
      [[ -z "$port_hy2" ]] && red "协议未安装！" && sleep 2 && changeport && return
      green "1: 更换 Hysteria 2 主端口 (原多端口自动重置删除)"
      green "2: 添加 Hysteria 2 多端口"
      green "3: 重置删除 Hysteria 2 多端口"
      green "0: 返回上层"
      readp "请选择【0-3】:" menu
      if [ "$menu" = "1" ]; then
        [ -n "$hy2_ports" ] && hy2deports
        local p=$(prompt_new_port "Hysteria 2" "$port_hy2")
        update_inbound_port "hy2-sb" "$p"
        restartsb && sbshare > /dev/null 2>&1
        blue "Hysteria 2 端口已变更为 $p"
      elif [ "$menu" = "2" ]; then
        green "1: 添加 Hysteria 2 范围端口"
        green "2: 添加 Hysteria 2 单端口"
        green "0: 返回上层"
        readp "请选择【0-2】:" menu
        port=$port_hy2
        if [ "$menu" = "1" ]; then
          fports && sbshare > /dev/null 2>&1 && changeport
        elif [ "$menu" = "2" ]; then
          fport && sbshare > /dev/null 2>&1 && changeport
        else
          changeport
        fi
      elif [ "$menu" = "3" ]; then
        if [ -n "$hy2_ports" ]; then
          hy2deports && sbshare > /dev/null 2>&1 && yellow "Hysteria 2 多端口已删除" && changeport
        else
          sbshare > /dev/null 2>&1 && yellow "Hysteria 2 未设置多端口" && changeport
        fi
      else
        changeport
      fi
      ;;
    19)
      [[ -z "$port_tu" ]] && red "协议未安装！" && sleep 2 && changeport && return
      green "1: 更换 TUIC 主端口 (原多端口自动重置删除)"
      green "2: 添加 TUIC 多端口"
      green "3: 重置删除 TUIC 多端口"
      green "0: 返回上层"
      readp "请选择【0-3】:" menu
      if [ "$menu" = "1" ]; then
        [ -n "$tu5_ports" ] && tu5deports
        local p=$(prompt_new_port "TUIC" "$port_tu")
        update_inbound_port "tuic5-sb" "$p"
        restartsb && sbshare > /dev/null 2>&1
        blue "TUIC 端口已变更为 $p"
      elif [ "$menu" = "2" ]; then
        green "1: 添加 TUIC 范围端口"
        green "2: 添加 TUIC 单端口"
        green "0: 返回上层"
        readp "请选择【0-2】:" menu
        port=$port_tu
        if [ "$menu" = "1" ]; then
          fports && sbshare > /dev/null 2>&1 && changeport
        elif [ "$menu" = "2" ]; then
          fport && sbshare > /dev/null 2>&1 && changeport
        else
          changeport
        fi
      elif [ "$menu" = "3" ]; then
        if [ -n "$tu5_ports" ]; then
          tu5deports && sbshare > /dev/null 2>&1 && yellow "Tuic-v5多端口已删除" && changeport
        else
          sbshare > /dev/null 2>&1 && yellow "Tuic-v5未设置多端口" && changeport
        fi
      else
        changeport
      fi
      ;;
    20)
      if [[ -n "$port_an" ]]; then
        local p=$(prompt_new_port "AnyTLS" "$port_an")
        update_inbound_port "anytls-sb" "$p"
        restartsb && sbshare > /dev/null 2>&1
        blue "AnyTLS端口已变更为 $p"
      else
        sb
      fi
      ;;
    21)
      [[ -z "$port_socks" ]] && red "协议未安装！" && sleep 2 && changeport && return
      local p=$(prompt_new_port "Socks" "$port_socks")
      update_inbound_port "socks-sb" "$p"
      restartsb && sbshare > /dev/null 2>&1
      blue "Socks端口已变更为 $p"
      ;;
    *)
      sb
      ;;
  esac
}

# --- Change UUID / VMess Path ---
changeuuid() {
  echo
  local clean_json=$(strip_json_comments "$SBFOLDER/sb.json")
  uuid_vl_re=$(echo "$clean_json" | jq -r '.inbounds[] | select(.tag == "vless-reality-sb") | .users[0].uuid // empty' 2>/dev/null | head -n 1)
  uuid_vl_ws=$(echo "$clean_json" | jq -r '.inbounds[] | select(.tag == "vless-ws-tls-sb") | .users[0].uuid // empty' 2>/dev/null | head -n 1)
  uuid_vl_hu=$(echo "$clean_json" | jq -r '.inbounds[] | select(.tag == "vless-hu-tls-sb") | .users[0].uuid // empty' 2>/dev/null | head -n 1)
  uuid_vm_ws=$(echo "$clean_json" | jq -r '.inbounds[] | select(.tag == "vmess-ws-sb") | .users[0].uuid // empty' 2>/dev/null | head -n 1)
  uuid_vm_ws_tls=$(echo "$clean_json" | jq -r '.inbounds[] | select(.tag == "vmess-ws-tls-sb") | .users[0].uuid // empty' 2>/dev/null | head -n 1)
  uuid_vm_hu_tls=$(echo "$clean_json" | jq -r '.inbounds[] | select(.tag == "vmess-hu-tls-sb") | .users[0].uuid // empty' 2>/dev/null | head -n 1)
  uuid_tr_tls=$(echo "$clean_json" | jq -r '.inbounds[] | select(.tag == "trojan-tls-sb") | .users[0].password // empty' 2>/dev/null | head -n 1)
  uuid_tr_ws_tls=$(echo "$clean_json" | jq -r '.inbounds[] | select(.tag == "trojan-ws-tls-sb") | .users[0].password // empty' 2>/dev/null | head -n 1)
  uuid_tr_hu_tls=$(echo "$clean_json" | jq -r '.inbounds[] | select(.tag == "trojan-hu-tls-sb") | .users[0].password // empty' 2>/dev/null | head -n 1)
  uuid_hy2=$(echo "$clean_json" | jq -r '.inbounds[] | select(.tag == "hy2-sb") | .users[0].password // empty' 2>/dev/null | head -n 1)
  uuid_tu=$(echo "$clean_json" | jq -r '.inbounds[] | select(.tag == "tuic5-sb") | .users[0].uuid // empty' 2>/dev/null | head -n 1)
  uuid_an=$(echo "$clean_json" | jq -r '.inbounds[] | select(.tag == "anytls-sb") | .users[0].password // empty' 2>/dev/null | head -n 1)
  uuid_vm_tcp=$(echo "$clean_json" | jq -r '.inbounds[] | select(.tag == "vmess-tcp-sb") | .users[0].uuid // empty' 2>/dev/null | head -n 1)
  uuid_vm_http=$(echo "$clean_json" | jq -r '.inbounds[] | select(.tag == "vmess-http-sb") | .users[0].uuid // empty' 2>/dev/null | head -n 1)
  uuid_vm_quic=$(echo "$clean_json" | jq -r '.inbounds[] | select(.tag == "vmess-quic-sb") | .users[0].uuid // empty' 2>/dev/null | head -n 1)
  uuid_vm_h2_tls=$(echo "$clean_json" | jq -r '.inbounds[] | select(.tag == "vmess-h2-tls-sb") | .users[0].uuid // empty' 2>/dev/null | head -n 1)
  uuid_vl_h2=$(echo "$clean_json" | jq -r '.inbounds[] | select(.tag == "vless-h2-tls-sb") | .users[0].uuid // empty' 2>/dev/null | head -n 1)
  uuid_tr_h2_tls=$(echo "$clean_json" | jq -r '.inbounds[] | select(.tag == "trojan-h2-tls-sb") | .users[0].password // empty' 2>/dev/null | head -n 1)
  uuid_vl_h2_re=$(echo "$clean_json" | jq -r '.inbounds[] | select(.tag == "vless-h2-reality-sb") | .users[0].uuid // empty' 2>/dev/null | head -n 1)
  socks_username=$(echo "$clean_json" | jq -r '.inbounds[] | select(.tag == "socks-sb") | .users[0].username // empty' 2>/dev/null | head -n 1)
  socks_password=$(echo "$clean_json" | jq -r '.inbounds[] | select(.tag == "socks-sb") | .users[0].password // empty' 2>/dev/null | head -n 1)

  green "当前各已安装协议独立的uuid (密码)："
  [[ -n "$uuid_vl_re" ]] && green "  VLESS-Reality: $uuid_vl_re"
  [[ -n "$uuid_vl_ws" ]] && green "  VLESS-WS-TLS:  $uuid_vl_ws"
  [[ -n "$uuid_vl_hu" ]] && green "  VLESS-HU-TLS:  $uuid_vl_hu"
  [[ -n "$uuid_vm_ws" ]] && green "  VMess-WS:      $uuid_vm_ws"
  [[ -n "$uuid_vm_ws_tls" ]] && green "  VMess-WS-TLS:  $uuid_vm_ws_tls"
  [[ -n "$uuid_vm_hu_tls" ]] && green "  VMess-HU-TLS:  $uuid_vm_hu_tls"
  [[ -n "$uuid_tr_tls" ]] && green "  Trojan-TLS:    $uuid_tr_tls"
  [[ -n "$uuid_tr_ws_tls" ]] && green "  Trojan-WS-TLS: $uuid_tr_ws_tls"
  [[ -n "$uuid_tr_hu_tls" ]] && green "  Trojan-HU-TLS: $uuid_tr_hu_tls"
  [[ -n "$uuid_hy2" ]] && green "  Hysteria 2:    $uuid_hy2"
  [[ -n "$uuid_tu" ]] && green "  Tuic-v5:       $uuid_tu"
  [[ -n "$uuid_an" ]] && green "  AnyTLS:        $uuid_an"
  [[ -n "$uuid_vm_tcp" ]] && green "  VMess-TCP:     $uuid_vm_tcp"
  [[ -n "$uuid_vm_http" ]] && green "  VMess-HTTP:    $uuid_vm_http"
  [[ -n "$uuid_vm_quic" ]] && green "  VMess-QUIC:    $uuid_vm_quic"
  [[ -n "$uuid_vm_h2_tls" ]] && green "  VMess-H2-TLS:  $uuid_vm_h2_tls"
  [[ -n "$uuid_vl_h2" ]] && green "  VLESS-H2-TLS:  $uuid_vl_h2"
  [[ -n "$uuid_tr_h2_tls" ]] && green "  Trojan-H2-TLS: $uuid_tr_h2_tls"
  [[ -n "$uuid_vl_h2_re" ]] && green "  VLESS-H2-Re:   $uuid_vl_h2_re"
  [[ -n "$socks_username" ]] && green "  Socks-User:    $socks_username"
  [[ -n "$socks_password" ]] && green "  Socks-Pass:    $socks_password"

  oldvmpath=$(echo "$clean_json" | jq -r ' (.inbounds[] | select(.tag == "vmess-ws-sb") | .transport.path) // empty')
  if [[ -n "$oldvmpath" ]]; then
    green "Vmess-WS的path路径：$oldvmpath"
  fi
  echo
  yellow "1：自定义/随机重置各协议的uuid (密码)"
  if [[ -n "$oldvmpath" ]]; then
    yellow "2：自定义Vmess-WS的path路径"
  fi
  yellow "0：返回上层"
  readp "请选择【0-2】:" menu
  if [ "$menu" = "1" ]; then
    readp "输入自定义 UUID (回车表示随机生成各协议独立 UUID):" menu
    if [ -z "$menu" ]; then
      uuid_vl_re=$("$SBFOLDER/sing-box" generate uuid)
      uuid_vl_ws=$("$SBFOLDER/sing-box" generate uuid)
      uuid_vl_hu=$("$SBFOLDER/sing-box" generate uuid)
      uuid_vm_ws=$("$SBFOLDER/sing-box" generate uuid)
      uuid_vm_ws_tls=$("$SBFOLDER/sing-box" generate uuid)
      uuid_vm_hu_tls=$("$SBFOLDER/sing-box" generate uuid)
      uuid_tr_tls=$("$SBFOLDER/sing-box" generate uuid)
      uuid_tr_ws_tls=$("$SBFOLDER/sing-box" generate uuid)
      uuid_tr_hu_tls=$("$SBFOLDER/sing-box" generate uuid)
      uuid_hy2=$("$SBFOLDER/sing-box" generate uuid)
      uuid_tu=$("$SBFOLDER/sing-box" generate uuid)
      uuid_an=$("$SBFOLDER/sing-box" generate uuid)
      uuid_vm_tcp=$("$SBFOLDER/sing-box" generate uuid)
      uuid_vm_http=$("$SBFOLDER/sing-box" generate uuid)
      uuid_vm_quic=$("$SBFOLDER/sing-box" generate uuid)
      uuid_vm_h2_tls=$("$SBFOLDER/sing-box" generate uuid)
      uuid_vl_h2=$("$SBFOLDER/sing-box" generate uuid)
      uuid_tr_h2_tls=$("$SBFOLDER/sing-box" generate uuid)
      uuid_vl_h2_re=$("$SBFOLDER/sing-box" generate uuid)
      socks_username=$("$SBFOLDER/sing-box" generate uuid)
      socks_password=$("$SBFOLDER/sing-box" generate uuid)
    else
      uuid_vl_re=$menu
      uuid_vl_ws=$menu
      uuid_vl_hu=$menu
      uuid_vm_ws=$menu
      uuid_vm_ws_tls=$menu
      uuid_vm_hu_tls=$menu
      uuid_tr_tls=$menu
      uuid_tr_ws_tls=$menu
      uuid_tr_hu_tls=$menu
      uuid_hy2=$menu
      uuid_tu=$menu
      uuid_an=$menu
      uuid_vm_tcp=$menu
      uuid_vm_http=$menu
      uuid_vm_quic=$menu
      uuid_vm_h2_tls=$menu
      uuid_vl_h2=$menu
      uuid_tr_h2_tls=$menu
      uuid_vl_h2_re=$menu
      socks_username=$menu
      socks_password=$menu
    fi
    for file in $SBFILES; do
      if [ -f "$file" ]; then
        if [[ $(basename "$file") == "sb.json" ]]; then
          jq \
            --arg vl_re "$uuid_vl_re" \
            --arg vl_ws "$uuid_vl_ws" \
            --arg vl_hu "$uuid_vl_hu" \
            --arg vm_ws "$uuid_vm_ws" \
            --arg vm_ws_tls "$uuid_vm_ws_tls" \
            --arg vm_hu_tls "$uuid_vm_hu_tls" \
            --arg tr_tls "$uuid_tr_tls" \
            --arg tr_ws_tls "$uuid_tr_ws_tls" \
            --arg tr_hu_tls "$uuid_tr_hu_tls" \
            --arg hy2 "$uuid_hy2" \
            --arg tu "$uuid_tu" \
            --arg an "$uuid_an" \
            --arg vm_tcp "$uuid_vm_tcp" \
            --arg vm_http "$uuid_vm_http" \
            --arg vm_quic "$uuid_vm_quic" \
            --arg vm_h2 "$uuid_vm_h2_tls" \
            --arg vl_h2 "$uuid_vl_h2" \
            --arg tr_h2 "$uuid_tr_h2_tls" \
            --arg vl_h2_re "$uuid_vl_h2_re" \
            --arg socks_u "$socks_username" \
            --arg socks_p "$socks_password" \
            --arg same "$menu" \
            '.inbounds[] |= ((
              if .tag == "vless-reality-sb" then .users[0].uuid = $vl_re
              elif .tag == "vless-ws-tls-sb" then .users[0].uuid = $vl_ws | .transport.path = ("/" + $vl_ws)
              elif .tag == "vless-hu-tls-sb" then .users[0].uuid = $vl_hu | .transport.path = ("/" + $vl_hu)
              elif .tag == "vmess-ws-sb" then .users[0].uuid = $vm_ws | .transport.path = ("/" + $vm_ws)
              elif .tag == "vmess-ws-tls-sb" then .users[0].uuid = $vm_ws_tls | .transport.path = ("/" + $vm_ws_tls)
              elif .tag == "vmess-hu-tls-sb" then .users[0].uuid = $vm_hu_tls | .transport.path = ("/" + $vm_hu_tls)
              elif .tag == "trojan-tls-sb" then .users[0].password = $tr_tls
              elif .tag == "trojan-ws-tls-sb" then .users[0].password = $tr_ws_tls | .transport.path = ("/" + $tr_ws_tls)
              elif .tag == "trojan-hu-tls-sb" then .users[0].password = $tr_hu_tls | .transport.path = ("/" + $tr_hu_tls)
              elif .tag == "hy2-sb" then .users[0].password = $hy2
              elif .tag == "tuic5-sb" then .users[0].uuid = $tu | .users[0].password = $tu
              elif .tag == "anytls-sb" then .users[0].password = $an
              elif .tag == "vmess-tcp-sb" then .users[0].uuid = $vm_tcp
              elif .tag == "vmess-http-sb" then .users[0].uuid = $vm_http
              elif .tag == "vmess-quic-sb" then .users[0].uuid = $vm_quic
              elif .tag == "vmess-h2-tls-sb" then .users[0].uuid = $vm_h2 | .transport.path = ("/" + $vm_h2)
              elif .tag == "vless-h2-tls-sb" then .users[0].uuid = $vl_h2 | .transport.path = ("/" + $vl_h2)
              elif .tag == "trojan-h2-tls-sb" then .users[0].password = $tr_h2 | .transport.path = ("/" + $tr_h2)
              elif .tag == "vless-h2-reality-sb" then .users[0].uuid = $vl_h2_re | .transport.path = ("/" + $vl_h2_re)
              elif .tag == "socks-sb" then .users[0].username = $socks_u | .users[0].password = $socks_p
              else . end
            )
              # 各协议使用同一个 UUID 时，路径加上协议名称，否则 443 反代无法区分
              | if $same != "" and .transport.path and (.tag | endswith("-tls-sb"))
                then .transport.path += "-" + (.tag | split("-tls-sb")[0])
                else . end
            )' "$file" > /tmp/tmp.json && mv /tmp/tmp.json "$file"
        fi
      fi
    done
    restartsb && sbshare > /dev/null 2>&1
    blue "已确认各协议的 UUID (密码)已更新完成！"
  elif [ "$menu" = "2" ]; then
    if [[ -z "$oldvmpath" ]]; then
      red "VMess-WS 协议未安装，无法修改其 Path 路径！" && sleep 2 && changeuuid
      return
    fi
    readp "请输入 VMess-WS 的 Path 路径 (回车表示保持不变):" menu
    if [ -n "$menu" ]; then
      vmpath=$menu
      [[ "$vmpath" != /* ]] && vmpath="/$vmpath"
      if ! valid_path "$vmpath"; then
        red "Path 只能包含字母、数字和 . _ ~ - /，且不能有连续的 /！" && sleep 2
        return
      fi
      for file in $SBFILES; do
        if [ -f "$file" ]; then
          jq --arg p "$vmpath" ' (.inbounds[] | select(.tag == "vmess-ws-sb")).transport.path = $p' "$file" > /tmp/tmp.json && mv /tmp/tmp.json "$file"
        fi
      done
      restartsb && sbshare > /dev/null 2>&1
    fi
    blue "已确认 VMess-WS 的 Path 路径：$(strip_json_comments "$SBFOLDER/sb.json" | jq -r ' (.inbounds[] | select(.tag == "vmess-ws-sb") | .transport.path) // empty')"
  fi
}

# --- Change IP Priority ---
changeip() {
  v4v6
  chip() {
    jq --arg strat "$rrpip" '
      (.outbounds[]) |= del(.domain_strategy) |
      if any(.route.rules[]?; .action == "resolve" and .domain_suffix == null and .rule_set == null and .geosite == null and .domain == null) then
        .route.rules |= map(if (.action == "resolve" and .domain_suffix == null and .rule_set == null and .geosite == null and .domain == null) then .strategy = $strat else . end)
      else
        .route.rules = [{"action": "resolve", "strategy": $strat}] + .route.rules
      end
    ' "$SBFOLDER/sb.json" > /tmp/sb.json && mv /tmp/sb.json "$SBFOLDER/sb.json"
    restartsb
  }
  readp "1: IPv4 优先\n2: IPv6 优先\n3: 仅 IPv4\n4: 仅 IPv6\n请选择:" choose
  if [[ $choose == "1" && -n $v4 ]]; then
    rrpip="prefer_ipv4" && chip && v4_6="IPV4优先出站($showv4)"
  elif [[ $choose == "2" && -n $v6 ]]; then
    rrpip="prefer_ipv6" && chip && v4_6="IPV6优先出站($showv6)"
  elif [[ $choose == "3" && -n $v4 ]]; then
    rrpip="ipv4_only" && chip && v4_6="仅IPV4出站($showv4)"
  elif [[ $choose == "4" && -n $v6 ]]; then
    rrpip="ipv6_only" && chip && v4_6="仅IPV6出站($showv6)"
  else 
    red "当前不存在你选择的IPV4/IPV6地址，或者输入错误" && changeip
  fi
  blue "当前已更换的IP优先级：${v4_6}" && sb
}

# --- Change Warp Wireguard settings ---
# 注册独立的 WARP 账户，写入 pvk / v6 / res；注册失败时返回 1，并保持这三个变量不变
warpwg() {
  local key_der priv pub response new_v6 client_id new_res
  key_der=$(openssl genpkey -algorithm X25519 -outform DER 2>/dev/null | base64 | tr -d '\n')
  priv=$(echo "$key_der" | base64 -d | tail -c 32 | base64)
  pub=$(echo "$key_der" | base64 -d | openssl pkey -inform DER -pubout -outform DER 2>/dev/null | tail -c 32 | base64)
  [ ${#priv} -eq 44 ] && [ ${#pub} -eq 44 ] || return 1
  response=$(curl -sL --tlsv1.3 --connect-timeout 5 --max-time 10 \
    -X POST 'https://api.cloudflareclient.com/v0a2158/reg' \
    -H 'CF-Client-Version: a-7.21-0721' \
    -H 'Content-Type: application/json' \
    -d '{"key": "'"$pub"'", "tos": "'"$(date -u +'%Y-%m-%dT%H:%M:%S.000Z')"'"}')
  new_v6=$(echo "$response" | jq -r '.config.interface.addresses.v6 // empty' 2>/dev/null)
  client_id=$(echo "$response" | jq -r '.config.client_id // empty' 2>/dev/null)
  new_res=$(echo "$client_id" | base64 -d 2>/dev/null | od -An -tu1 | awk 'NF == 3 {print "[" $1 "," $2 "," $3 "]"}')
  [ -n "$new_v6" ] && [ -n "$new_res" ] || return 1
  pvk="$priv" v6="$new_v6" res="$new_res"
}

# 用临时实例测试一个 WARP 对端 (账户取自 pvk / v6 / res)，能通时返回 0
test_warp_peer() {
  local addr="$1" port="$2" dir listen pid rc=1
  dir=$(mktemp -d) || return 1
  while true; do
    listen=$(shuf -i 20000-32000 -n 1)
    ss -tnl 2>/dev/null | awk '{print $4}' | grep -q ":$listen\$" || break
  done
  jq -n --arg k "$pvk" --arg v6 "$v6/128" --argjson r "$res" --arg a "$addr" --argjson p "$port" \
    --argjson l "$listen" --arg s "${ipv:-prefer_ipv4}" '{
      log: {disabled: true},
      dns: {servers: [{tag: "remote-dns", type: "udp", server: "1.1.1.1"}], strategy: $s},
      inbounds: [{type: "socks", listen: "127.0.0.1", listen_port: $l}],
      endpoints: [{type: "wireguard", tag: "warp-out", address: ["172.16.0.2/32", $v6], private_key: $k,
        peers: [{address: $a, port: $p, public_key: "bmXOC+F1FxEMF9dyiK2H5/1SUtzH0JuVo51h2wPfgyo=",
          allowed_ips: ["0.0.0.0/0", "::/0"], reserved: $r}]}],
      route: {final: "warp-out", default_domain_resolver: "remote-dns"}
    }' > "$dir/warp.json"
  "$SBFOLDER/sing-box" run -c "$dir/warp.json" >/dev/null 2>&1 &
  pid=$!
  sleep 0.5
  curl -sm5 -o /dev/null -x "socks5://127.0.0.1:$listen" https://1.1.1.1/cdn-cgi/trace && rc=0
  kill "$pid" 2>/dev/null
  wait "$pid" 2>/dev/null
  rm -rf "$dir"
  return $rc
}

# 安装时选出能连通的 WARP 官方对端，写入 endip / endport；最多约 1 分钟，全部不通时保留默认对端并返回 1
select_warp_peer() {
  local domain="$endip" addrs=() addr port start=$SECONDS
  endport=2408
  # 默认对端测试两次，避免只是碰巧遇到一条坏连接
  test_warp_peer "$domain" 2408 && return 0
  test_warp_peer "$domain" 2408 && return 0
  yellow "默认的 WARP 对端不通，正在尝试其他官方对端..."
  curl -4sm5 -o /dev/null https://1.1.1.1/cdn-cgi/trace && addrs+=(162.159.192.1)
  curl -6sm5 -o /dev/null 'https://[2606:4700:4700::1111]/cdn-cgi/trace' && addrs+=(2606:4700:d0::a29f:c001)
  for port in 2408 4500 500 1701; do
    for addr in "${addrs[@]}"; do
      [ $((SECONDS - start)) -ge 55 ] && return 1
      if test_warp_peer "$addr" "$port"; then
        endip="$addr" endport="$port"
        return 0
      fi
    done
  done
  return 1
}

# 检测 sing-box 正在使用的 WARP 连接：0 正常，1 不通，2 无法检测 (未启用分流或 Sing-box 未运行)
test_warp_live() {
  [ -f "$WARP_HEALTH_CONF" ] || return 2
  local addr=$(jq -r '.experimental.clash_api.external_controller // empty' "$WARP_HEALTH_CONF" 2>/dev/null)
  local secret=$(jq -r '.experimental.clash_api.secret // empty' "$WARP_HEALTH_CONF" 2>/dev/null)
  local url code
  for url in https://1.1.1.1/cdn-cgi/trace https://8.8.8.8/; do
    code=$(curl -sm8 --noproxy '*' -o /dev/null -w '%{http_code}' -H "Authorization: Bearer $secret" \
      "http://$addr/proxies/warp-out/delay?timeout=5000&url=$url")
    case "$code" in
      200) return 0 ;;
      503|504) ;;
      *) return 2 ;;
    esac
  done
  return 1
}

test_warp_204() {
  local clean_json=$(strip_json_comments "$SBFOLDER/sb.json")
  local ep_json=$(echo "$clean_json" | jq '.endpoints // []' 2>/dev/null)
  
  if [ -z "$ep_json" ] || [ "$ep_json" = "[]" ]; then
    echo "未配置 (不存在 WireGuard 出站)"
    return
  fi

  local sb_bin=""
  if [ -f "$SBFOLDER/sing-box" ]; then
    sb_bin="$SBFOLDER/sing-box"
  elif command -v sing-box >/dev/null 2>&1; then
    sb_bin="sing-box"
  elif [ -f "/var/Sing-Box-DuolaD/sing-box" ]; then
    sb_bin="/var/Sing-Box-DuolaD/sing-box"
  fi

  if [ -z "$sb_bin" ]; then
    echo "未知 (未找到 sing-box 内核)"
    return
  fi

  cat <<EOF > /tmp/sb_warp_test.json
{
  "log": { "disabled": true },
  "inbounds": [
    {
      "type": "socks",
      "tag": "socks-test",
      "listen": "127.0.0.1",
      "listen_port": 49151
    }
  ],
  "endpoints": $ep_json,
  "outbounds": [
    {
      "type": "direct",
      "tag": "direct"
    }
  ],
  "route": {
    "rules": [
      {
        "outbound": "warp-out"
      }
    ]
  }
}
EOF

  "$sb_bin" run -c /tmp/sb_warp_test.json >/dev/null 2>&1 &
  local test_pid=$!
  sleep 1.2

  local http_code=$(curl -s4m4 -o /dev/null -w "%{http_code}" --socks5 127.0.0.1:49151 https://www.google.com/generate_204 2>/dev/null)
  if [ "$http_code" != "204" ]; then
    http_code=$(curl -s6m4 -o /dev/null -w "%{http_code}" --socks5 127.0.0.1:49151 https://www.google.com/generate_204 2>/dev/null)
  fi

  kill -9 $test_pid >/dev/null 2>&1
  wait $test_pid 2>/dev/null
  rm -f /tmp/sb_warp_test.json

  if [ "$http_code" = "204" ]; then
    echo "HTTP 204 (连通成功)"
  else
    echo "失败 (HTTP ${http_code:-000} / 无法连通)"
  fi
}

test_warp_ip() {
  local clean_json=$(strip_json_comments "$SBFOLDER/sb.json")
  local ep_json=$(echo "$clean_json" | jq '.endpoints // []' 2>/dev/null)
  
  if [ -z "$ep_json" ] || [ "$ep_json" = "[]" ]; then
    echo -e "  ├── IPv4 出口: ${red}未配置 (不存在 WireGuard 出站)${plain}"
    echo -e "  └── IPv6 出口: ${red}未配置 (不存在 WireGuard 出站)${plain}"
    return
  fi

  local sb_bin=""
  if [ -f "$SBFOLDER/sing-box" ]; then
    sb_bin="$SBFOLDER/sing-box"
  elif command -v sing-box >/dev/null 2>&1; then
    sb_bin="sing-box"
  elif [ -f "/var/Sing-Box-DuolaD/sing-box" ]; then
    sb_bin="/var/Sing-Box-DuolaD/sing-box"
  fi

  if [ -z "$sb_bin" ]; then
    echo -e "  ├── IPv4 出口: ${red}未找到 sing-box 内核${plain}"
    echo -e "  └── IPv6 出口: ${red}未找到 sing-box 内核${plain}"
    return
  fi

  cat <<EOF > /tmp/sb_warp_test.json
{
  "log": { "disabled": true },
  "inbounds": [
    {
      "type": "socks",
      "tag": "socks-test",
      "listen": "127.0.0.1",
      "listen_port": 49151
    }
  ],
  "endpoints": $ep_json,
  "outbounds": [
    {
      "type": "direct",
      "tag": "direct"
    }
  ],
  "route": {
    "rules": [
      {
        "outbound": "warp-out"
      }
    ]
  }
}
EOF

  "$sb_bin" run -c /tmp/sb_warp_test.json >/dev/null 2>&1 &
  local test_pid=$!
  sleep 1.5

  check_proxy_ip_info 49151

  kill -9 $test_pid >/dev/null 2>&1
  wait $test_pid 2>/dev/null
  rm -f /tmp/sb_warp_test.json
}


test_ss_204() {
  local ss_tag="$1"
  local clean_json=$(strip_json_comments "$SBFOLDER/sb.json")
  local ss_outbound=$(echo "$clean_json" | jq --arg tag "$ss_tag" '.outbounds[]? | select(.tag == $tag)' 2>/dev/null)
  if [ -z "$ss_outbound" ] || [ "$ss_outbound" = "null" ]; then
    echo "未配置 ($ss_tag)"
    return
  fi

  local sb_bin=""
  if [ -f "$SBFOLDER/sing-box" ]; then
    sb_bin="$SBFOLDER/sing-box"
  elif command -v sing-box >/dev/null 2>&1; then
    sb_bin="sing-box"
  elif [ -f "/var/Sing-Box-DuolaD/sing-box" ]; then
    sb_bin="/var/Sing-Box-DuolaD/sing-box"
  fi

  if [ -z "$sb_bin" ]; then
    echo "未知 (未找到 sing-box 内核)"
    return
  fi

  cat <<EOF > /tmp/sb_ss_test.json
{
  "log": { "disabled": false, "level": "warn" },
  "inbounds": [
    {
      "type": "socks",
      "tag": "socks-test",
      "listen": "127.0.0.1",
      "listen_port": 49152
    }
  ],
  "outbounds": [
    $ss_outbound,
    {
      "type": "direct",
      "tag": "direct"
    }
  ],
  "route": {
    "rules": [
      {
        "outbound": "$ss_tag"
      }
    ]
  }
}
EOF

  "$sb_bin" run -c /tmp/sb_ss_test.json > /tmp/sb_ss_test.log 2>&1 &
  local test_pid=$!
  sleep 1.2

  local http_code=$(curl -s4m4 -o /dev/null -w "%{http_code}" --socks5 127.0.0.1:49152 https://www.google.com/generate_204 2>/dev/null)
  if [ "$http_code" != "204" ]; then
    http_code=$(curl -s6m4 -o /dev/null -w "%{http_code}" --socks5 127.0.0.1:49152 https://www.google.com/generate_204 2>/dev/null)
  fi

  kill -9 $test_pid >/dev/null 2>&1
  wait $test_pid 2>/dev/null

  if [ "$http_code" = "204" ]; then
    rm -f /tmp/sb_ss_test.json /tmp/sb_ss_test.log
    echo "HTTP 204 (连通成功)"
  else
    local err_hint=""
    if [ -f /tmp/sb_ss_test.log ]; then
      err_hint=$(grep -Ei "error|fail|invalid|FATAL" /tmp/sb_ss_test.log | tail -n 1)
    fi
    rm -f /tmp/sb_ss_test.json /tmp/sb_ss_test.log
    if [ -n "$err_hint" ]; then
      echo "失败 (HTTP ${http_code:-000} / $err_hint)"
    else
      echo "失败 (HTTP ${http_code:-000} / 无法连通)"
    fi
  fi
}

changewg() {
  local clean_json=$(strip_json_comments "$SBFOLDER/sb.json")
  wgipv6=$(echo "$clean_json" | jq -r 'first((.endpoints[]? | select(.tag == "warp-out")), (.outbounds[]? | select(.tag == "warp-out")), (.endpoints[]? | select(.type == "wireguard")), (.outbounds[]? | select(.type == "wireguard"))) | (.address[1] // .local_address[1] // "") | split("/")[0]' 2>/dev/null)
  wgprkey=$(echo "$clean_json" | jq -r 'first((.endpoints[]? | select(.tag == "warp-out")), (.outbounds[]? | select(.tag == "warp-out")), (.endpoints[]? | select(.type == "wireguard")), (.outbounds[]? | select(.type == "wireguard"))) | .private_key // empty' 2>/dev/null)
  wgres=$(echo "$clean_json" | jq -c 'first((.endpoints[]? | select(.tag == "warp-out")), (.outbounds[]? | select(.tag == "warp-out")), (.endpoints[]? | select(.type == "wireguard")), (.outbounds[]? | select(.type == "wireguard"))) | (.peers[0].reserved // .reserved // empty)' 2>/dev/null)
  wgip=$(echo "$clean_json" | jq -r 'first((.endpoints[]? | select(.tag == "warp-out")), (.outbounds[]? | select(.tag == "warp-out")), (.endpoints[]? | select(.type == "wireguard")), (.outbounds[]? | select(.type == "wireguard"))) | (.peers[0].address // .server // empty)' 2>/dev/null)
  wgpo=$(echo "$clean_json" | jq -r 'first((.endpoints[]? | select(.tag == "warp-out")), (.outbounds[]? | select(.tag == "warp-out")), (.endpoints[]? | select(.type == "wireguard")), (.outbounds[]? | select(.type == "wireguard"))) | (.peers[0].port // .server_port // empty)' 2>/dev/null)

  echo
  green "当前warp-wireguard可更换的参数如下："
  green "Private_key私钥：$wgprkey"
  green "IPV6地址：$wgipv6"
  green "Reserved值：$wgres"
  green "对端IP：$wgip:$wgpo"
  if [ -f "$WARP_HEALTH_CONF" ]; then
    get_proxy_state warp-out warp-out
    echo -e "${green}当前连接状态：${plain}$PROXY_STATE"
  fi
  echo
  yellow "1: 更换注册 WARP-WireGuard 账户"
  yellow "2: 更换 WARP-WireGuard 对端 IP 与端口 (不建议随意改动)"
  yellow "3: 测试 WireGuard 出站连通性 (204 响应)"
  yellow "4: 测试 WARP-WireGuard IP (IPv4/IPv6 & 地区)"
  yellow "0: 返回上层"
  readp "请选择【0-4】:" menu
  if [ "$menu" = "1" ]; then
    local reg_ok=1
    if warpwg; then
      green "最新随机生成普通 WARP-WireGuard 账户如下"
      blue "Private_key私钥：$pvk"
      blue "IPV6地址：$v6"
      blue "reserved值：$res"
      yellow "以下三项直接回车即使用这个新账户"
    else
      reg_ok=0
      red "WARP 账户注册失败，可稍后重试，或手动输入已有账户 (Private_key 直接回车则取消)"
    fi
    echo
    readp "输入自定义 Private_key:" menu_key
    if [ -z "$menu_key" ]; then
      if [ "$reg_ok" = 0 ]; then
        yellow "已取消，账户保持不变"
        sleep 2
        changewg
        return
      fi
      menu_key=$pvk
    fi
    readp "输入自定义 IPv6 地址:" menu_ip
    if [ -z "$menu_ip" ]; then
      [ "$menu_key" = "$pvk" ] && menu_ip=$v6 || menu_ip=$wgipv6
    fi
    readp "输入自定义 Reserved 值 (格式：数字,数字,数字)，回车则使用新账户的值，自定义账户则为 0,0,0:" menu_res
    menu_res=$(echo "$menu_res" | tr -d '[] ')
    if [ -z "$menu_res" ]; then
      [ "$menu_key" = "$pvk" ] && menu_res=$(echo "$res" | tr -d '[]') || menu_res="0,0,0"
    fi
    if ! jq -en --arg r "$menu_res" '$r | test("^[0-9]+,[0-9]+,[0-9]+$") and (split(",") | all(.[]; tonumber <= 255))' >/dev/null 2>&1; then
      red "Reserved 值格式错误，账户保持不变"
      sleep 2
      changewg
      return
    fi
    
    # Use JQ for clean and robust updates on sb.json
    jq --arg key "$menu_key" --arg ip "$menu_ip/128" --argjson res "$(jq -cn --arg r "$menu_res" '$r | split(",") | map(tonumber)')" \
       '(if any(.endpoints[]?; .tag == "warp-out") then (.endpoints[] | select(.tag == "warp-out")) else (.endpoints[] | select(.type == "wireguard")) end) |= (.private_key = $key | .address[1] = $ip | .peers[0].reserved = $res)' \
       "$SBFOLDER/sb.json" > /tmp/sb.json && mv /tmp/sb.json "$SBFOLDER/sb.json"
        
    restartsb
    green "设置结束"
  elif [ "$menu" = "2" ]; then
    echo
    red "⚠️ 提示：对端 IP/Endpoint 为 WARP 连接通讯的关键入口，非特殊网络需求不建议随意改动！"
    echo
    local check_v4=$(get_public_ipv4)
    local check_v6=""
    if ip addr show 2>/dev/null | grep -q "inet6 [23]"; then
      check_v6=$(get_public_ipv6)
    fi

    local net_type="unknown"
    local opt_v4_idx=""
    local opt_v6_idx=""
    local max_idx=1

    if [ -n "$check_v4" ] && [ -n "$check_v6" ]; then
      net_type="双栈网络 (IPv4 + IPv6)"
      opt_v4_idx="2"
      opt_v6_idx="3"
      max_idx=3
    elif [ -n "$check_v4" ]; then
      net_type="IPv4 Only"
      opt_v4_idx="2"
      max_idx=2
    elif [ -n "$check_v6" ]; then
      net_type="IPv6 Only"
      opt_v6_idx="2"
      max_idx=2
    else
      net_type="未识别 (默认允许双栈切换)"
      opt_v4_idx="2"
      opt_v6_idx="3"
      max_idx=3
    fi

    green "网络检测结果：当前服务器为【$net_type】"
    echo
    yellow "1: 手动输入自定义对端 IP/域名 和 端口"
    if [ -n "$opt_v4_idx" ]; then
      yellow "${opt_v4_idx}: 更换至 IPv4 Endpoint (162.159.192.1)"
    fi
    if [ -n "$opt_v6_idx" ]; then
      yellow "${opt_v6_idx}: 更换至 IPv6 Endpoint (2606:4700:d0::a29f:c001)"
    fi
    yellow "0: 返回上层"
    readp "请选择【0-${max_idx}】:" sub_menu

    if [ "$sub_menu" = "1" ]; then
      readp "输入自定义对端 IP 或域名 [当前: $wgip] (回车保持不变):" menu_endip
      [ -z "$menu_endip" ] && menu_endip=$wgip
      readp "输入自定义对端端口 Port [当前: ${wgpo:-2408}] (回车保持不变):" menu_endpo
      [ -z "$menu_endpo" ] && menu_endpo=${wgpo:-2408}
      
      jq --arg ip "$menu_endip" --argjson port "$menu_endpo" \
         '(if any(.endpoints[]?; .tag == "warp-out") then (.endpoints[] | select(.tag == "warp-out")) else (.endpoints[] | select(.type == "wireguard")) end) |= (.peers[0].address = $ip | .peers[0].port = $port)' \
         "$SBFOLDER/sb.json" > /tmp/sb.json && mv /tmp/sb.json "$SBFOLDER/sb.json"
      restartsb
      green "warp-wireguard对端IP/Endpoint设置结束"
    elif [ -n "$opt_v4_idx" ] && [ "$sub_menu" = "$opt_v4_idx" ]; then
      local target_port=${wgpo:-2408}
      jq --arg ip "162.159.192.1" --argjson port "$target_port" \
         '(if any(.endpoints[]?; .tag == "warp-out") then (.endpoints[] | select(.tag == "warp-out")) else (.endpoints[] | select(.type == "wireguard")) end) |= (.peers[0].address = $ip | .peers[0].port = $port)' \
         "$SBFOLDER/sb.json" > /tmp/sb.json && mv /tmp/sb.json "$SBFOLDER/sb.json"
      restartsb
      green "已成功更改为 IPv4 Endpoint：162.159.192.1:$target_port (端口保持不变)"
    elif [ -n "$opt_v6_idx" ] && [ "$sub_menu" = "$opt_v6_idx" ]; then
      local target_port=${wgpo:-2408}
      jq --arg ip "2606:4700:d0::a29f:c001" --argjson port "$target_port" \
         '(if any(.endpoints[]?; .tag == "warp-out") then (.endpoints[] | select(.tag == "warp-out")) else (.endpoints[] | select(.type == "wireguard")) end) |= (.peers[0].address = $ip | .peers[0].port = $port)' \
         "$SBFOLDER/sb.json" > /tmp/sb.json && mv /tmp/sb.json "$SBFOLDER/sb.json"
      restartsb
      green "已成功更改为 IPv6 Endpoint：[2606:4700:d0::a29f:c001]:$target_port (端口保持不变)"
    else
      changewg
    fi
  elif [ "$menu" = "3" ]; then
    echo
    green "正在进行 WireGuard 出站连通性测试 (https://www.google.com/generate_204)..."
    test_warp_live
    case $? in
      0) green "Sing-box 正在使用的 WARP 连接：正常" ;;
      1) red "Sing-box 正在使用的 WARP 连接：不通" ;;
      *) yellow "Sing-box 正在使用的 WARP 连接：无法检测 (未设置 WARP 分流或 Sing-box 未运行)" ;;
    esac
    yellow "以下为另外新建一条临时连接的测试，结果不代表正在使用的连接："
    local test_res=$(test_warp_204)
    if [[ "$test_res" == *"204"* ]]; then
      green "测试结果：$test_res"
    else
      red "测试结果：$test_res"
    fi
    echo
    readp "按回车键返回..." temp_input
    changewg
  elif [ "$menu" = "4" ]; then
    echo
    green "正在进行 WireGuard 出站 IP 及地区检测 (使用新建的临时连接)..."
    echo
    test_warp_ip
    echo
    readp "按回车键返回..." temp_input
    changewg
  else
    changeserv
  fi
}

# --- Change Reality Domain / Acme Certificate ---
changeym() {
  result_vl_vm_hy_tu
  local clean_json=$(strip_json_comments "$SBFOLDER/sb.json")
  
  echo
  green "证书及域名管理与协议增删："
  echo
  green "1：新增协议"
  green "2：修改现有协议配置"
  green "3：更换/重置现有全协议 UUID 与密码"
  green "4：SSL 证书设置"
  green "5：删除协议"
  green "0：返回上层"
  readp "请选择【0-5】:" menu
  
  if [ "$menu" = "1" ]; then
    add_protocol
    changeym
  elif [ "$menu" = "2" ]; then
    modify_protocol_config
    changeym
  elif [ "$menu" = "3" ]; then
    changeuuid
    changeym
  elif [ "$menu" = "4" ]; then
    ssl_certificate_settings
    changeym
  elif [ "$menu" = "5" ]; then
    delete_protocol
    changeym
  else
    sb
  fi
}

config_apply_cert() {
  local target_type="$1"
  echo "$target_type" > /var/Sing-Box-DuolaD/cert_type.log
  
  if [[ "$target_type" == "self" ]]; then
    cp -f /var/Sing-Box-DuolaD/self_cert.pem /var/Sing-Box-DuolaD/cert.pem
    cp -f /var/Sing-Box-DuolaD/self_private.key /var/Sing-Box-DuolaD/private.key
  elif [[ "$target_type" == "ip" ]]; then
    cp -f /var/Sing-Box-DuolaD/ip_cert.pem /var/Sing-Box-DuolaD/cert.pem
    cp -f /var/Sing-Box-DuolaD/ip_private.key /var/Sing-Box-DuolaD/private.key
  elif [[ "$target_type" == "domain" ]]; then
    cp -f /var/Sing-Box-DuolaD/domain_cert.pem /var/Sing-Box-DuolaD/cert.pem
    cp -f /var/Sing-Box-DuolaD/domain_private.key /var/Sing-Box-DuolaD/private.key
  fi
  
  cp -f /var/Sing-Box-DuolaD/cert.pem "$SBFOLDER/cert.pem" 2>/dev/null
  cp -f /var/Sing-Box-DuolaD/private.key "$SBFOLDER/private.key" 2>/dev/null
  
  restartsb
  sbshare > /dev/null 2>&1
  done_msg "已成功切换并应用生效证书为：$target_type"
  sleep 2
}

ssl_deploy_menu() {
  echo
  green "部署/更新证书："
  echo "1: 部署/更新 自签证书"
  echo "2: 部署/更新 纯 IP 证书"
  echo "3: 部署/更新 域名证书"
  echo "0: 返回上层"
  readp "请选择【0-3】:" opt
  case "$opt" in
    1)
      cert_type="self"
      local cur_self_dom=$(get_self_domain)
      local new_self_dom="$cur_self_dom"
      if [[ -s "/var/Sing-Box-DuolaD/self_cert.pem" && -s "/var/Sing-Box-DuolaD/self_private.key" ]]; then
        echo -e "当前自签证书伪装域名为: ${cyan}$cur_self_dom${plain}"
        readp "是否需要修改自签证书伪装域名？[Y/N] (默认不修改):" change_dom_choice
        if [[ "$change_dom_choice" =~ ^[Yy]$ ]]; then
          readp "请输入新的自签证书伪装域名 (回车使用 $cur_self_dom):" input_self_dom
          new_self_dom=${input_self_dom:-$cur_self_dom}
        fi
      else
        readp "请输入自签证书伪装域名 (回车默认使用 dl.delivery.mp.microsoft.com):" input_self_dom
        new_self_dom=${input_self_dom:-dl.delivery.mp.microsoft.com}
      fi
      mkdir -p /var/Sing-Box-DuolaD
      echo "$new_self_dom" > /var/Sing-Box-DuolaD/self_domain.log
      
      setup_caddy_cert
      config_apply_cert "self"
      
      if [[ -n "$(protos_using_cert self)" ]]; then
        yellow "\n提示：自签证书及其密钥指纹已更新，所有使用自签证书的协议需要重新导出并更新客户端代理配置信息才能正常连接！"
        sleep 3
      fi
      ;;
    2)
      cert_type="ip"
      rm -f /var/Sing-Box-DuolaD/ip_cert_mode.log
      select_ip_cert_mode
      setup_caddy_cert
      if [[ "$cert_type" == "ip" ]]; then
        cp -f /var/Sing-Box-DuolaD/cert.pem /var/Sing-Box-DuolaD/ip_cert.pem
        cp -f /var/Sing-Box-DuolaD/private.key /var/Sing-Box-DuolaD/ip_private.key
        config_apply_cert "ip"
      fi
      ;;
    3)
      cert_type="domain"
      ym_domain=""
      rm -f /var/Sing-Box-DuolaD/acme_provider.log /var/Sing-Box-DuolaD/dns_api.log
      
      echo
      while true; do
        readp "请输入解析或需要申请证书的域名 (如 sub.domain.com 或 *.domain.com):" ym_domain
        if [[ -z "$ym_domain" ]]; then
          red "域名不能为空，请重新输入！"
        else
          break
        fi
      done

      local is_wildcard=false
      if [[ "$ym_domain" == \*.* ]]; then
        is_wildcard=true
      fi

      local acme_mode_choice=""
      if $is_wildcard; then
        echo
        yellow "检测到您输入的是泛域名 ($ym_domain)！"
        blue "根据 ACME 协议规范，泛域名证书强制要求使用 DNS API 验证模式。"
        acme_mode_choice="2"
      else
        echo
        green "请选择域名证书验证模式："
        echo "1: HTTP 80 端口 / Caddy 反代验证模式 (推荐，零 API 密钥配置，默认)"
        echo "2: DNS API 验证模式 (需配置 Cloudflare / DNSPod / 阿里云 API 密钥)"
        readp "请选择【1-2】 (默认回车选择 1):" acme_mode_choice
        acme_mode_choice=${acme_mode_choice:-1}
      fi

      if [[ "$acme_mode_choice" == "2" ]]; then
        echo
        green "请选择托管域名解析服务商："
        echo "1: Cloudflare"
        echo "2: 腾讯云 DNSPod"
        echo "3: 阿里云 Aliyun"
        readp "请选择【1-3】:" dns_prov_choice
        local dns_provider=""
        case "$dns_prov_choice" in
          1)
            dns_provider="dns_cf"
            yellow "请选择 Cloudflare DNS API 验证方式："
            yellow "1. API Token (推荐)"
            yellow "2. Global API Key"
            readp "请选择【1-2】 (默认 1):" cf_choice
            cf_choice=${cf_choice:-1}
            if [[ "$cf_choice" == "1" ]]; then
              readp "请输入 Cloudflare Account ID (账户ID)：" cf_acc_id
              readp "请输入 Cloudflare DNS API Token (API令牌)：" cf_token
              mkdir -p /var/Sing-Box-DuolaD
              echo "dns_cf|token|$cf_acc_id|$cf_token" > /var/Sing-Box-DuolaD/dns_api.log
            else
              readp "请输入登录 Cloudflare 的注册邮箱地址：" cf_email
              readp "请复制 Cloudflare 的 Global API Key：" cf_key
              mkdir -p /var/Sing-Box-DuolaD
              echo "dns_cf|key|$cf_email|$cf_key" > /var/Sing-Box-DuolaD/dns_api.log
            fi
            ;;
          2)
            dns_provider="dns_dp"
            readp "请复制腾讯云 DNSPod 的 DP_Id：" dp_id
            readp "请复制腾讯云 DNSPod 的 DP_Key：" dp_key
            mkdir -p /var/Sing-Box-DuolaD
            echo "dns_dp|$dp_id|$dp_key" > /var/Sing-Box-DuolaD/dns_api.log
            ;;
          3)
            dns_provider="dns_ali"
            readp "请复制阿里云 Aliyun 的 Ali_Key：" ali_key
            readp "请复制阿里云 Aliyun 的 Ali_Secret：" ali_secret
            mkdir -p /var/Sing-Box-DuolaD
            echo "dns_ali|$ali_key|$ali_secret" > /var/Sing-Box-DuolaD/dns_api.log
            ;;
          *)
            red "输入错误，取消申请！"
            return
            ;;
        esac
        echo "$dns_provider" > /var/Sing-Box-DuolaD/acme_provider.log
      else
        local resolved_ip=$(dig +short "$ym_domain" 2>/dev/null || nslookup "$ym_domain" 2>/dev/null | awk '/Address:/ {print $2}' | tail -n 1)
        if [[ -z "$resolved_ip" ]]; then
          resolved_ip=$(ping -c 1 -W 2 "$ym_domain" 2>/dev/null | head -n 1 | grep -oE '[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+')
        fi
        local vps_ip=$(get_server_ip)
        if [[ "$resolved_ip" != "$vps_ip" ]]; then
          yellow "警告：域名解析IP ($resolved_ip) 与本机IP ($vps_ip) 不符！"
          readp "是否强行继续申请？[Y/N] (默认不继续):" force_req
          if [[ "$force_req" =~ ^[Yy]$ ]]; then
            :
          else
            return
          fi
        fi
      fi
      mkdir -p /var/Sing-Box-DuolaD
      echo "$ym_domain" > /var/Sing-Box-DuolaD/domain.log
      setup_caddy_cert
      if [[ "$cert_type" == "domain" ]]; then
        cp -f /var/Sing-Box-DuolaD/cert.pem /var/Sing-Box-DuolaD/domain_cert.pem
        cp -f /var/Sing-Box-DuolaD/private.key /var/Sing-Box-DuolaD/domain_private.key
        config_apply_cert "domain"
      fi
      ;;
    *)
      return
      ;;
  esac
}

ssl_uninstall_menu() {
  echo
  green "卸载证书："
  echo "1: 卸载 自签证书"
  echo "2: 卸载 纯 IP 证书"
  echo "3: 卸载 域名证书"
  echo "0: 返回上层"
  readp "请选择【0-3】:" opt
  
  local target_type=""
  local target_name=""
  case "$opt" in
    1) target_type="self"; target_name="自签证书" ;;
    2) target_type="ip"; target_name="纯 IP 证书" ;;
    3) target_type="domain"; target_name="域名证书" ;;
    *) return ;;
  esac

  local cert_file="/var/Sing-Box-DuolaD/${target_type}_cert.pem"
  if [[ ! -s "$cert_file" ]]; then
    red "该证书 ($target_name) 未部署，无需卸载！" && sleep 2
    return
  fi

  local proto_names=("VLESS-Reality" "VLESS-WS-TLS" "VLESS-HTTPUpgrade-TLS" "VLESS-H2-TLS" "VLESS-HTTP2-REALITY" "VMess-WS" "VMess-WS-TLS" "VMess-HTTPUpgrade-TLS" "VMess-TCP" "VMess-HTTP" "VMess-QUIC" "VMess-H2-TLS" "Trojan-TLS" "Trojan-WS-TLS" "Trojan-HTTPUpgrade-TLS" "Trojan-H2-TLS" "Shadowsocks" "Hysteria 2" "Tuic-v5" "AnyTLS" "Socks")
  local proto_tags=("vless-reality-sb" "vless-ws-tls-sb" "vless-hu-tls-sb" "vless-h2-tls-sb" "vless-h2-reality-sb" "vmess-ws-sb" "vmess-ws-tls-sb" "vmess-hu-tls-sb" "vmess-tcp-sb" "vmess-http-sb" "vmess-quic-sb" "vmess-h2-tls-sb" "trojan-tls-sb" "trojan-ws-tls-sb" "trojan-hu-tls-sb" "trojan-h2-tls-sb" "shadowsocks-sb" "hy2-sb" "tuic5-sb" "anytls-sb" "socks-sb")

  local affected_protocols=()
  local using=$(protos_using_cert "$target_type")
  local i
  for ((i=0; i<${#proto_names[@]}; i++)); do
    grep -qxF -- "${proto_tags[$i]}" <<< "$using" && affected_protocols+=("${proto_names[$i]}")
  done

  if [[ ${#affected_protocols[@]} -gt 0 ]]; then
    red "\n无法卸载！检测到以下依赖该证书 ($target_name) 的运行中协议："
    for name in "${affected_protocols[@]}"; do
      yellow " - $name"
    done
    yellow "\n请先在【修改现有协议配置】或【切换当前全部协议依赖证书】中将这些协议切换至其它证书，再进行卸载！"
    sleep 4
    return
  fi

  readp "确认卸载 $target_name 吗？[Y/N] (默认不卸载):" confirm_uninst
  if [[ ! "$confirm_uninst" =~ ^[Yy]$ ]]; then
    return
  fi

  rm -f "/var/Sing-Box-DuolaD/${target_type}_cert.pem" "/var/Sing-Box-DuolaD/${target_type}_private.key"
  drop_cert_renewals "$target_type"
  # 卸载的是默认证书时，默认改为其他已部署的证书
  if [[ "$(cat /var/Sing-Box-DuolaD/cert_type.log 2>/dev/null || echo "self")" == "$target_type" ]]; then
    local other
    for other in self ip domain; do
      [[ -s "/var/Sing-Box-DuolaD/${other}_cert.pem" && -s "/var/Sing-Box-DuolaD/${other}_private.key" ]] || continue
      echo "$other" > /var/Sing-Box-DuolaD/cert_type.log
      cp -f "/var/Sing-Box-DuolaD/${other}_cert.pem" /var/Sing-Box-DuolaD/cert.pem
      cp -f "/var/Sing-Box-DuolaD/${other}_private.key" /var/Sing-Box-DuolaD/private.key
      break
    done
  fi
  # Caddy 不再加载已删除的证书，否则下次重启会失败
  if [[ -f /usr/local/bin/caddy ]]; then
    write_caddyfile && caddy_running && restart_caddy
  fi

  blue "\n证书 $target_name 已成功卸载清理！"
  sleep 2
}

ssl_preset_default_menu() {
  echo
  green "切换预设默认依赖证书："
  yellow "说明：此选项将对后续新增的协议生效，对当前已有的协议不生效。"
  echo
  echo "1: 后续默认使用 自签证书"
  echo "2: 后续默认使用 纯 IP 证书"
  echo "3: 后续默认使用 域名证书"
  echo "0: 返回上层"
  readp "请选择【0-3】:" opt
  
  local target_type=""
  local target_name=""
  case "$opt" in
    1) target_type="self"; target_name="自签证书" ;;
    2) target_type="ip"; target_name="纯 IP 证书" ;;
    3) target_type="domain"; target_name="域名证书" ;;
    *) return ;;
  esac

  if [[ ! -s "/var/Sing-Box-DuolaD/${target_type}_cert.pem" || ! -s "/var/Sing-Box-DuolaD/${target_type}_private.key" ]]; then
    red "所选证书类型 ($target_name) 未部署！请先进行部署。" && sleep 2
    return
  fi

  readp "确认将后续新增协议的默认证书切换为 $target_name 吗？[Y/N] (默认不切换):" confirm_opt
  if [[ ! "$confirm_opt" =~ ^[Yy]$ ]]; then
    return
  fi

  echo "$target_type" > /var/Sing-Box-DuolaD/cert_type.log
  blue "预设默认依赖证书已成功切换为：$target_name"
  sleep 2
}

ssl_switch_all_protocols_menu() {
  echo
  green "切换当前全部协议依赖证书："
  yellow "说明：此选项将对当前已有的所有协议生效。"
  echo
  echo "1: 将所有现有协议证书切换至 自签证书"
  echo "2: 将所有现有协议证书切换至 纯 IP 证书"
  echo "3: 将所有现有协议证书切换至 域名证书"
  echo "0: 返回上层"
  readp "请选择【0-3】:" opt

  local target_type=""
  local target_name=""
  case "$opt" in
    1) target_type="self"; target_name="自签证书" ;;
    2) target_type="ip"; target_name="纯 IP 证书" ;;
    3) target_type="domain"; target_name="域名证书" ;;
    *) return ;;
  esac

  if [[ ! -s "/var/Sing-Box-DuolaD/${target_type}_cert.pem" || ! -s "/var/Sing-Box-DuolaD/${target_type}_private.key" ]]; then
    red "所选证书类型 ($target_name) 未部署！请先进行部署。" && sleep 2
    return
  fi

  readp "确认将所有现有协议的证书切换为 $target_name 吗？[Y/N] (默认不切换):" confirm_opt
  if [[ ! "$confirm_opt" =~ ^[Yy]$ ]]; then
    return
  fi

  # 清除单独绑定，全部协议跟随默认证书
  rm -f /var/Sing-Box-DuolaD/proto_certs.log
  local f_conf
  for f_conf in "$SBFOLDER/conf"/*.json; do
    jq -e '.inbounds[0].tls.certificate_path != null' "$f_conf" >/dev/null 2>&1 || continue
    jq '.inbounds[0].tls.certificate_path = "/var/Sing-Box-DuolaD/cert.pem" | .inbounds[0].tls.key_path = "/var/Sing-Box-DuolaD/private.key"' \
       "$f_conf" > /tmp/tmp.json && mv /tmp/tmp.json "$f_conf"
  done

  config_apply_cert "$target_type"
  blue "\n所有现有协议证书已成功切换至：$target_name"
  yellow "提示：证书配置已变更，请重新导出并更新客户端的代理配置信息，以确保正常连接！"
  sleep 3
}

ssl_certificate_settings() {
  echo
  green "SSL 证书管理设置："
  echo
  
  local has_self=false
  local has_ip=false
  local has_domain=false
  [[ -s "/var/Sing-Box-DuolaD/self_cert.pem" && -s "/var/Sing-Box-DuolaD/self_private.key" ]] && has_self=true
  [[ -s "/var/Sing-Box-DuolaD/ip_cert.pem" && -s "/var/Sing-Box-DuolaD/ip_private.key" ]] && has_ip=true
  [[ -s "/var/Sing-Box-DuolaD/domain_cert.pem" && -s "/var/Sing-Box-DuolaD/domain_private.key" ]] && has_domain=true

  # 默认类型的证书文件缺失时才从 cert.pem 补上；cert.pem 可能是其他类型的证书，要先核对
  if [[ -s "/var/Sing-Box-DuolaD/cert.pem" && -s "/var/Sing-Box-DuolaD/private.key" ]]; then
    local cert_type_log=$(cat /var/Sing-Box-DuolaD/cert_type.log 2>/dev/null || echo "self")
    local cert_has_ip=false
    openssl x509 -noout -text -in /var/Sing-Box-DuolaD/cert.pem 2>/dev/null | grep -q "IP Address:" && cert_has_ip=true
    if [[ "$cert_type_log" == "self" ]] && ! $has_self; then
      restore_self_cert && has_self=true
    elif [[ "$cert_type_log" == "ip" ]] && ! $has_ip && $cert_has_ip; then
      cp -f /var/Sing-Box-DuolaD/cert.pem /var/Sing-Box-DuolaD/ip_cert.pem
      cp -f /var/Sing-Box-DuolaD/private.key /var/Sing-Box-DuolaD/ip_private.key
      has_ip=true
    elif [[ "$cert_type_log" == "domain" ]] && ! $has_domain && ! $cert_has_ip && \
         ! is_self_signed_file /var/Sing-Box-DuolaD/cert.pem; then
      cp -f /var/Sing-Box-DuolaD/cert.pem /var/Sing-Box-DuolaD/domain_cert.pem
      cp -f /var/Sing-Box-DuolaD/private.key /var/Sing-Box-DuolaD/domain_private.key
      has_domain=true
    fi
  fi

  local active_type="未知"
  if [[ -f "/var/Sing-Box-DuolaD/cert_type.log" ]]; then
    local ctype=$(cat /var/Sing-Box-DuolaD/cert_type.log)
    if [[ "$ctype" == "self" ]]; then
      active_type="自签证书"
    elif [[ "$ctype" == "ip" ]]; then
      active_type="纯 IP 证书"
    elif [[ "$ctype" == "domain" ]]; then
      active_type="域名证书"
    fi
  fi

  echo -e "当前设备已部署的证书状况："
  if $has_self; then
    echo -e " - ${green}自签证书${plain}: ${green}已部署${plain} (伪装域名: $(get_self_domain))"
  else
    echo -e " - ${green}自签证书${plain}: ${yellow}未部署${plain}"
  fi
  
  if $has_ip; then
    local ip_val=$(get_server_ip)
    echo -e " - ${green}纯 IP 证书${plain}: ${green}已部署${plain} (IP: $ip_val)"
  else
    echo -e " - ${green}纯 IP 证书${plain}: ${yellow}未部署${plain}"
  fi
  
  if $has_domain; then
    local dm_val=$(cat /var/Sing-Box-DuolaD/domain.log 2>/dev/null)
    echo -e " - ${green}域名证书${plain}: ${green}已部署${plain} (域名: ${dm_val:-未知})"
  else
    echo -e " - ${green}域名证书${plain}: ${yellow}未部署${plain}"
  fi
  echo -e "当前预设默认依赖证书类型: ${cyan}$active_type${plain}"
  echo

  echo "1: 部署/更新证书"
  echo "2: 卸载证书"
  echo "3: 切换预设默认依赖证书"
  echo "4: 切换当前全部协议依赖证书"
  echo "0: 返回上层"
  readp "请选择【0-4】:" main_opt

  case "$main_opt" in
    1) ssl_deploy_menu; ssl_certificate_settings ;;
    2) ssl_uninstall_menu; ssl_certificate_settings ;;
    3) ssl_preset_default_menu; ssl_certificate_settings ;;
    4) ssl_switch_all_protocols_menu; ssl_certificate_settings ;;
    *) return ;;
  esac
}

modify_protocol_config() {
  result_vl_vm_hy_tu
  local clean_json=$(strip_json_comments "$SBFOLDER/sb.json")

  local proto_names=("VLESS-Reality" "VLESS-WS-TLS" "VLESS-HTTPUpgrade-TLS" "VLESS-H2-TLS" "VLESS-HTTP2-REALITY" "VMess-WS" "VMess-WS-TLS" "VMess-HTTPUpgrade-TLS" "VMess-TCP" "VMess-HTTP" "VMess-QUIC" "VMess-H2-TLS" "Trojan-TLS" "Trojan-WS-TLS" "Trojan-HTTPUpgrade-TLS" "Trojan-H2-TLS" "Shadowsocks" "Hysteria2" "TUIC" "AnyTLS" "Socks")
  local proto_tags=("vless-reality-sb" "vless-ws-tls-sb" "vless-hu-tls-sb" "vless-h2-tls-sb" "vless-h2-reality-sb" "vmess-ws-sb" "vmess-ws-tls-sb" "vmess-hu-tls-sb" "vmess-tcp-sb" "vmess-http-sb" "vmess-quic-sb" "vmess-h2-tls-sb" "trojan-tls-sb" "trojan-ws-tls-sb" "trojan-hu-tls-sb" "trojan-h2-tls-sb" "shadowsocks-sb" "hy2-sb" "tuic5-sb" "anytls-sb" "socks-sb")
  local proto_vars=("vl_re" "vl_ws_tls" "vl_hu_tls" "vl_h2_tls" "vl_h2_re" "vm_ws" "vm_ws_tls" "vm_hu_tls" "vm_tcp" "vm_http" "vm_quic" "vm_h2_tls" "tr_tls" "tr_ws_tls" "tr_hu_tls" "tr_h2_tls" "ss" "hy2" "tu" "an" "socks")

  local active_names=()
  local active_tags=()
  local active_vars=()
  
  local i
  for ((i=0; i<${#proto_names[@]}; i++)); do
    local tag="${proto_tags[$i]}"
    local var="${proto_vars[$i]}"
    if [[ -f "$SBFOLDER/conf/${tag}.json" ]]; then
      active_names+=("${proto_names[$i]}")
      active_tags+=("$tag")
      active_vars+=("$var")
    fi
  done

  if [[ ${#active_names[@]} -eq 0 ]]; then
    red "当前没有安装任何协议，无法修改配置！" && sleep 2
    return
  fi

  echo
  green "请选择要修改配置的协议："
  for ((i=0; i<${#active_names[@]}; i++)); do
    echo -e "$((i+1))：${active_names[$i]}"
  done
  echo "0：返回上层"
  readp "请选择【0-${#active_names[@]}】:" choice
  if [[ -z "$choice" || "$choice" == "0" ]]; then
    return
  fi

  if [[ "$choice" -lt 1 || "$choice" -gt ${#active_names[@]} ]]; then
    red "选择无效！" && sleep 2 && modify_protocol_config
    return
  fi

  local sel_idx=$((choice-1))
  local sel_name="${active_names[$sel_idx]}"
  local sel_tag="${active_tags[$sel_idx]}"
  local sel_var="${active_vars[$sel_idx]}"
  local file_path="$SBFOLDER/conf/${sel_tag}.json"

  local has_uuid=false
  local has_password=false
  local has_path=false
  local has_reality=false
  local is_ss=false
  local is_socks=false

  if [[ "$sel_var" == "vl_re" || "$sel_var" == "vl_h2_re" ]]; then
    has_uuid=true
    has_reality=true
  elif [[ "$sel_var" == "vl_ws_tls" || "$sel_var" == "vl_hu_tls" || "$sel_var" == "vl_h2_tls" || \
          "$sel_var" == "vm_ws" || "$sel_var" == "vm_ws_tls" || "$sel_var" == "vm_hu_tls" || \
          "$sel_var" == "vm_tcp" || "$sel_var" == "vm_http" || "$sel_var" == "vm_quic" || \
          "$sel_var" == "vm_h2_tls" || "$sel_var" == "vl_h2_tls" || "$sel_var" == "tu" ]]; then
    has_uuid=true
  fi

  if [[ "$sel_var" == "vl_ws_tls" || "$sel_var" == "vl_hu_tls" || "$sel_var" == "vm_ws" || \
        "$sel_var" == "vm_ws_tls" || "$sel_var" == "vm_hu_tls" || "$sel_var" == "tr_ws_tls" || \
        "$sel_var" == "tr_hu_tls" || "$sel_var" == "vl_h2_tls" || "$sel_var" == "vm_h2_tls" || \
        "$sel_var" == "tr_h2_tls" || "$sel_var" == "vl_h2_re" ]]; then
    has_path=true
  fi

  if [[ "$sel_var" == "tr_tls" || "$sel_var" == "tr_ws_tls" || "$sel_var" == "tr_hu_tls" || \
        "$sel_var" == "tr_h2_tls" || "$sel_var" == "hy2" || "$sel_var" == "tu" || "$sel_var" == "an" ]]; then
    has_password=true
  fi

  if [[ "$sel_var" == "ss" ]]; then
    is_ss=true
  elif [[ "$sel_var" == "socks" ]]; then
    is_socks=true
  fi

  local need_ssl=false
  if [[ "$sel_var" == "vl_ws_tls" || "$sel_var" == "vl_hu_tls" || "$sel_var" == "vl_h2_tls" || \
        "$sel_var" == "vm_ws_tls" || "$sel_var" == "vm_hu_tls" || "$sel_var" == "vm_h2_tls" || \
        "$sel_var" == "tr_tls" || "$sel_var" == "tr_ws_tls" || "$sel_var" == "tr_hu_tls" || \
        "$sel_var" == "tr_h2_tls" || "$sel_var" == "hy2" || "$sel_var" == "tu" || "$sel_var" == "an" ]]; then
    need_ssl=true
  fi

  echo
  green "请选择要更改的配置项："
  local opt_num=1
  local map_opts=()

  echo "${opt_num}：更改端口 (Port)"
  map_opts+=("port")
  opt_num=$((opt_num+1))

  if $has_uuid; then
    echo "${opt_num}：更改 UUID"
    map_opts+=("uuid")
    opt_num=$((opt_num+1))
  fi

  if $has_password; then
    echo "${opt_num}：更改密码 (Password)"
    map_opts+=("password")
    opt_num=$((opt_num+1))
  fi

  if $has_path; then
    echo "${opt_num}：更改 Path (路径)"
    map_opts+=("path")
    opt_num=$((opt_num+1))
  fi

  if $has_reality; then
    echo "${opt_num}：更改 Reality 伪装域名/SNI"
    map_opts+=("reality_domain")
    opt_num=$((opt_num+1))
    echo "${opt_num}：更换 Reality 密钥对"
    map_opts+=("reality_keys")
    opt_num=$((opt_num+1))
    echo "${opt_num}：更改密钥交换方式 (当前: $(reality_kex_name "$(get_reality_kex "$sel_var")"))"
    map_opts+=("reality_kex")
    opt_num=$((opt_num+1))
  fi

  if $is_ss; then
    echo "${opt_num}：更改密码 (Password)"
    map_opts+=("ss_password")
    opt_num=$((opt_num+1))
    echo "${opt_num}：更改加密方式 (Method)"
    map_opts+=("ss_method")
    opt_num=$((opt_num+1))
  fi

  if $is_socks; then
    echo "${opt_num}：更改用户名 (Username)"
    map_opts+=("socks_username")
    opt_num=$((opt_num+1))
    echo "${opt_num}：更改密码 (Password)"
    map_opts+=("socks_password")
    opt_num=$((opt_num+1))
  fi

  local can_caddy=false
  if [[ "$sel_tag" == "vless-ws-tls-sb" || "$sel_tag" == "vless-hu-tls-sb" || "$sel_tag" == "vless-h2-tls-sb" || \
        "$sel_tag" == "vmess-ws-tls-sb" || "$sel_tag" == "vmess-hu-tls-sb" || "$sel_tag" == "vmess-h2-tls-sb" || \
        "$sel_tag" == "trojan-ws-tls-sb" || "$sel_tag" == "trojan-hu-tls-sb" || "$sel_tag" == "trojan-h2-tls-sb" ]]; then
    can_caddy=true
  fi

  if $can_caddy; then
    local cur_mode=$(get_proto_mode "$sel_tag")
    local mode_desc="经过 Caddy 443 反代模式"
    [[ "$cur_mode" == "direct" ]] && mode_desc="Sing-Box 直连 TLS 模式"
    echo "${opt_num}：切换传输模式 (当前: ${mode_desc})"
    map_opts+=("toggle_caddy_mode")
    opt_num=$((opt_num+1))
  fi

  if $need_ssl; then
    echo "${opt_num}: 更改绑定的 SSL 证书类型 (自签/IP/域名)"
    map_opts+=("change_ssl_type")
    opt_num=$((opt_num+1))
  fi

  echo "0: 返回上层"
  readp "请选择【0-$((opt_num-1))】:" edit_choice
  if [[ -z "$edit_choice" || "$edit_choice" == "0" ]]; then
    return
  fi

  if [[ "$edit_choice" -lt 1 || "$edit_choice" -ge "$opt_num" ]]; then
    red "选择无效！" && sleep 2 && modify_protocol_config
    return
  fi

  local selected_action="${map_opts[$((edit_choice-1))]}"
  local config_changed=false

  case "$selected_action" in
    toggle_caddy_mode)
      local cur_mode=$(get_proto_mode "$sel_tag")
      local new_mode="direct"
      [[ "$cur_mode" == "direct" ]] && new_mode="caddy"
      
      local new_mode_desc="Caddy 443 反代模式"
      [[ "$new_mode" == "direct" ]] && new_mode_desc="Sing-Box 直连 TLS 模式"
      
      if [[ "$new_mode" == "caddy" ]] && port_443_taken; then
        red "端口 443 已被其他程序占用，无法切换到 Caddy 443 反代模式！" && sleep 2
        return
      fi
      set_proto_mode "$sel_tag" "$new_mode"
      if [[ "$new_mode" == "caddy" ]] && ! caddy_running; then
        use_caddy="true"
        if ! caddyservice; then
          set_proto_mode "$sel_tag" "$cur_mode"
          [[ -f /usr/local/bin/caddy ]] && write_caddyfile
          red "没有切换传输模式，该协议仍为直连" && sleep 2
          return
        fi
      fi
      if [[ "$new_mode" == "caddy" ]] && fix_caddy_paths "$sel_tag"; then
        yellow "Path 与其他反代协议重复或无法使用，已更换为新的随机路径"
      fi
      if [[ "$new_mode" == "direct" ]]; then
        local p_cert=$(bound_cert_type "$sel_tag")
        
        local cpath="/var/Sing-Box-DuolaD/cert.pem"
        local kpath="/var/Sing-Box-DuolaD/private.key"
        if [[ "$p_cert" == "self" && -f "/var/Sing-Box-DuolaD/self_cert.pem" ]]; then
          cpath="/var/Sing-Box-DuolaD/self_cert.pem"; kpath="/var/Sing-Box-DuolaD/self_private.key"
        elif [[ "$p_cert" == "ip" && -f "/var/Sing-Box-DuolaD/ip_cert.pem" ]]; then
          cpath="/var/Sing-Box-DuolaD/ip_cert.pem"; kpath="/var/Sing-Box-DuolaD/ip_private.key"
        elif [[ "$p_cert" == "domain" && -f "/var/Sing-Box-DuolaD/domain_cert.pem" ]]; then
          cpath="/var/Sing-Box-DuolaD/domain_cert.pem"; kpath="/var/Sing-Box-DuolaD/domain_private.key"
        fi
        
        local sname=$(cat /var/Sing-Box-DuolaD/domain.log 2>/dev/null || get_self_domain)
        sname="${sname#\*.}"
        jq --arg cert "$cpath" --arg key "$kpath" --arg sni "$sname" \
           '.inbounds[0].tls.enabled = true | .inbounds[0].tls.server_name = $sni | .inbounds[0].tls.certificate_path = $cert | .inbounds[0].tls.key_path = $key' \
           "$file_path" > /tmp/tmp.json && mv /tmp/tmp.json "$file_path"
      fi
      apply_proto_mode "$sel_tag"
      
      config_changed=true
      blue "\n传输模式已成功切换为：${new_mode_desc}"
      ;;
    port)
      local current_port=$(jq -r '.inbounds[0].listen_port // empty' "$file_path")
      readp "请输入新端口 (当前为: ${current_port:-自动分配}, 回车自动分配随机空闲端口)：" new_port
      
      is_port_in_use_local() {
        local p="$1"
        if [[ -n $(ss -tunlp | grep -w tcp | awk '{print $5}' | sed 's/.*://g' | grep -w "$p") ]] || \
           [[ -n $(ss -tunlp | grep -w udp | awk '{print $5}' | sed 's/.*://g' | grep -w "$p") ]]; then
          return 0
        fi
        local check_tag
        for check_tag in "${proto_tags[@]}"; do
          if [[ "$check_tag" != "$sel_tag" ]]; then
            local p_val=$(jq -r '.inbounds[0].listen_port // empty' "$SBFOLDER/conf/${check_tag}.json" 2>/dev/null)
            if [[ "$p_val" == "$p" ]]; then
              return 0
            fi
          fi
        done
        return 1
      }
      
      if [[ -z "$new_port" ]]; then
        while true; do
          new_port=$(shuf -i 10000-65535 -n 1)
          if ! is_port_in_use_local "$new_port"; then
            break
          fi
        done
        blue "已自动分配可用端口：$new_port"
      else
        if [[ "$new_port" -lt 1 || "$new_port" -gt 65535 ]]; then
          red "端口号不合法！" && sleep 2
          return
        fi
        if is_port_in_use_local "$new_port"; then
          yellow "警告：端口 $new_port 已被占用或与其它协议冲突！"
          readp "是否继续强制使用该端口？[Y/N] (默认不使用):" force_p
          if [[ ! "$force_p" =~ ^[Yy]$ ]]; then
            return
          fi
        fi
      fi
      
      jq --argjson p "$new_port" '.inbounds[0].listen_port = $p' "$file_path" > /tmp/tmp.json && mv /tmp/tmp.json "$file_path"
      config_changed=true
      blue "端口修改完成，新端口为: $new_port"
      ;;
      
    uuid)
      local current_uuid=$(jq -r '.inbounds[0].users[0].uuid // empty' "$file_path")
      readp "请输入新 UUID (当前为: $current_uuid, 回车自动生成随机 UUID)：" new_uuid
      if [[ -z "$new_uuid" ]]; then
        new_uuid=$(cat /proc/sys/kernel/random/uuid 2>/dev/null || cat /proc/sys/kernel/random/uuid)
      fi
      
      if [[ "$sel_var" == "tu" ]]; then
        jq --arg u "$new_uuid" '.inbounds[0].users[0].uuid = $u | .inbounds[0].users[0].password = $u' "$file_path" > /tmp/tmp.json && mv /tmp/tmp.json "$file_path"
      else
        jq --arg u "$new_uuid" '.inbounds[0].users[0].uuid = $u' "$file_path" > /tmp/tmp.json && mv /tmp/tmp.json "$file_path"
      fi
      config_changed=true
      blue "UUID修改完成，新UUID为: $new_uuid"
      ;;

    password)
      local current_pwd=$(jq -r '.inbounds[0].users[0].password // empty' "$file_path")
      readp "请输入新密码 (当前为: $current_pwd, 回车自动生成随机密码)：" new_pwd
      if [[ -z "$new_pwd" ]]; then
        new_pwd=$(cat /proc/sys/kernel/random/uuid 2>/dev/null || cat /proc/sys/kernel/random/uuid)
      fi
      jq --arg p "$new_pwd" '.inbounds[0].users[0].password = $p' "$file_path" > /tmp/tmp.json && mv /tmp/tmp.json "$file_path"
      config_changed=true
      blue "密码修改完成，新密码为: $new_pwd"
      ;;

    path)
      local current_path=$(jq -r '.inbounds[0].transport.path // empty' "$file_path")
      readp "请输入新 Path 路径 (当前为: $current_path, 回车自动生成随机路径)：" new_path
      if [[ -z "$new_path" ]]; then
        new_path="/$(cat /proc/sys/kernel/random/uuid 2>/dev/null || cat /proc/sys/kernel/random/uuid)"
      fi
      [[ ! "$new_path" =~ ^/ ]] && new_path="/$new_path"
      if ! valid_path "$new_path"; then
        red "Path 只能包含字母、数字和 . _ ~ - /，且不能有连续的 /！" && sleep 2
        return
      fi
      if path_in_use "$sel_tag" "$new_path"; then
        red "Path $new_path 已被其他协议使用，请换一个！" && sleep 2
        return
      fi
      jq --arg p "$new_path" '.inbounds[0].transport.path = $p' "$file_path" > /tmp/tmp.json && mv /tmp/tmp.json "$file_path"
      config_changed=true
      blue "Path路径修改完成，新Path为: $new_path"
      ;;

    reality_domain)
      local current_dom=$(jq -r '.inbounds[0].tls.server_name // empty' "$file_path")
      readp "请输入新 Reality 伪装域名/SNI (当前为: $current_dom, 回车默认 www.samsung.com)：" new_dom
      [[ -z "$new_dom" ]] && new_dom="www.samsung.com"
      jq --arg d "$new_dom" '.inbounds[0].tls.server_name = $d | .inbounds[0].tls.reality.handshake.server = $d' "$file_path" > /tmp/tmp.json && mv /tmp/tmp.json "$file_path"
      config_changed=true
      blue "Reality伪装域名修改完成，新域名为: $new_dom"
      ;;

    reality_keys)
      local reality_keys=$("$SBFOLDER/sing-box" generate reality-keypair)
      local private_key=$(echo "$reality_keys" | awk '/PrivateKey/{print $NF}' | tr -d '"')
      local public_key=$(echo "$reality_keys" | awk '/PublicKey/{print $NF}' | tr -d '"')
      local short_id=$(openssl rand -hex 8)
      init_reality_fps
      # 两种 Reality 协议共用同一个公钥和 short_id，必须一起更换，否则另一个会认证失败
      local re_file
      for re_file in "$SBFOLDER/conf/vless-reality-sb.json" "$SBFOLDER/conf/vless-h2-reality-sb.json"; do
        [[ -f "$re_file" ]] || continue
        jq --arg priv "$private_key" --arg sid "$short_id" \
           '.inbounds[0].tls.reality.private_key = $priv | .inbounds[0].tls.reality.short_id = [$sid]' \
           "$re_file" > /tmp/tmp.json && mv /tmp/tmp.json "$re_file"
      done
      echo "$private_key" > "$SBFOLDER/reality_private.key"
      echo "$public_key" > "$SBFOLDER/public.key"
      config_changed=true
      blue "Reality 密钥对更换完成！"
      [[ -f "$SBFOLDER/conf/vless-reality-sb.json" && -f "$SBFOLDER/conf/vless-h2-reality-sb.json" ]] && \
        yellow "两种 Reality 协议共用密钥，已同时更换，请重新导入这两个节点"
      yellow "私钥: $private_key"
      yellow "公钥: $public_key"
      ;;

    reality_kex)
      local reality_kex=""
      select_reality_kex "$sel_name"
      if [[ "$reality_kex" == "$(get_reality_kex "$sel_var")" ]]; then
        yellow "密钥交换方式没有变化"
      else
        # 只影响客户端配置，服务端会自动协商，不需要重启
        set_reality_kex "$sel_var" "$reality_kex"
        sbshare > /dev/null 2>&1
        blue "密钥交换方式修改完成，客户端指纹已更新为: $(get_reality_fp "$sel_var")"
        yellow "请重新导入节点或订阅配置后生效"
      fi
      ;;

    ss_password)
      local current_pwd=$(jq -r '.inbounds[0].password // empty' "$file_path")
      readp "请输入新 Shadowsocks 密码 (当前为: $current_pwd, 回车自动生成随机密码)：" new_pwd
      if [[ -z "$new_pwd" ]]; then
        new_pwd=$(cat /proc/sys/kernel/random/uuid 2>/dev/null || cat /proc/sys/kernel/random/uuid)
      fi
      jq --arg p "$new_pwd" '.inbounds[0].password = $p' "$file_path" > /tmp/tmp.json && mv /tmp/tmp.json "$file_path"
      config_changed=true
      blue "Shadowsocks密码修改完成"
      ;;

    ss_method)
      local current_method=$(jq -r '.inbounds[0].method // empty' "$file_path")
      echo
      green "请选择 Shadowsocks 加密方式 (当前为: $current_method)："
      local ss_methods=("aes-128-gcm" "aes-256-gcm" "chacha20-ietf-poly1305" "xchacha20-ietf-poly1305" "2022-blake3-aes-128-gcm" "2022-blake3-aes-256-gcm" "2022-blake3-chacha20-poly1305")
      for ((i=0; i<${#ss_methods[@]}; i++)); do
        echo "$((i+1)): ${ss_methods[$i]}"
      done
      readp "请选择【1-${#ss_methods[@]}】:" sm_choice
      if [[ -n "$sm_choice" && "$sm_choice" -ge 1 && "$sm_choice" -le ${#ss_methods[@]} ]]; then
        local new_method="${ss_methods[$((sm_choice-1))]}"
        jq --arg m "$new_method" '.inbounds[0].method = $m' "$file_path" > /tmp/tmp.json && mv /tmp/tmp.json "$file_path"
        config_changed=true
        blue "Shadowsocks 加密方式已变更为: $new_method"
      else
        red "选择无效！"
      fi
      ;;

    socks_username)
      local current_user=$(jq -r '.inbounds[0].users[0].username // empty' "$file_path")
      readp "请输入新 Socks 用户名 (当前为: $current_user):" new_user
      if [[ -n "$new_user" ]]; then
        jq --arg u "$new_user" '.inbounds[0].users[0].username = $u' "$file_path" > /tmp/tmp.json && mv /tmp/tmp.json "$file_path"
        config_changed=true
        blue "Socks 用户名修改完成"
      fi
      ;;

    socks_password)
      local current_pwd=$(jq -r '.inbounds[0].users[0].password // empty' "$file_path")
      readp "请输入新 Socks 密码 (当前为: $current_pwd, 回车自动生成随机密码):" new_pwd
      if [[ -z "$new_pwd" ]]; then
        new_pwd=$(cat /proc/sys/kernel/random/uuid 2>/dev/null || cat /proc/sys/kernel/random/uuid)
      fi
      jq --arg p "$new_pwd" '.inbounds[0].users[0].password = $p' "$file_path" > /tmp/tmp.json && mv /tmp/tmp.json "$file_path"
      config_changed=true
      blue "Socks 密码修改完成"
      ;;

    change_ssl_type)
      local has_self=false
      local has_ip=false
      local has_domain=false
      
      [[ -s "/var/Sing-Box-DuolaD/self_cert.pem" && -s "/var/Sing-Box-DuolaD/self_private.key" ]] && has_self=true
      [[ -s "/var/Sing-Box-DuolaD/ip_cert.pem" && -s "/var/Sing-Box-DuolaD/ip_private.key" ]] && has_ip=true
      [[ -s "/var/Sing-Box-DuolaD/domain_cert.pem" && -s "/var/Sing-Box-DuolaD/domain_private.key" ]] && has_domain=true
      
      if ! $has_self && ! $has_ip && ! $has_domain; then
        red "当前设备未部署任何 SSL 证书，请先去证书管理部署证书！" && sleep 2
        return
      fi
      
      echo
      green "可供选用的已部署证书如下："
      local cert_num=1
      local cert_map=()
      if $has_self; then
        echo "${cert_num}: 自签证书 ($(get_self_domain))"
        cert_map+=("self")
        cert_num=$((cert_num+1))
      fi
      if $has_ip; then
        local ip_val=$(get_server_ip)
        echo "${cert_num}: 纯 IP 证书 (IP: $ip_val)"
        cert_map+=("ip")
        cert_num=$((cert_num+1))
      fi
      if $has_domain; then
        local dm_val=$(cat /var/Sing-Box-DuolaD/domain.log 2>/dev/null)
        echo "${cert_num}: 域名证书 (域名: ${dm_val:-未知})"
        cert_map+=("domain")
        cert_num=$((cert_num+1))
      fi
      echo "0: 取消修改"
      readp "请选择【0-$((cert_num-1))】:" choice_cert
      if [[ -z "$choice_cert" || "$choice_cert" == "0" ]]; then
        return
      fi
      
      local chosen_cert_type="${cert_map[$((choice_cert-1))]}"
      
      if [[ "$sel_var" == "vl_ws_tls" || "$sel_var" == "vl_hu_tls" || "$sel_var" == "vl_h2_tls" || \
            "$sel_var" == "vm_ws_tls" || "$sel_var" == "vm_hu_tls" || "$sel_var" == "vm_h2_tls" || \
            "$sel_var" == "tr_ws_tls" || "$sel_var" == "tr_hu_tls" || "$sel_var" == "tr_h2_tls" ]]; then
        touch /var/Sing-Box-DuolaD/proto_certs.log
        sed -i "/^${sel_tag}:/d" /var/Sing-Box-DuolaD/proto_certs.log
        echo "${sel_tag}:${chosen_cert_type}" >> /var/Sing-Box-DuolaD/proto_certs.log
      fi
      
      local cpath="/var/Sing-Box-DuolaD/${chosen_cert_type}_cert.pem"
      local kpath="/var/Sing-Box-DuolaD/${chosen_cert_type}_private.key"
      jq --arg cert "$cpath" --arg key "$kpath" \
         '.inbounds[0].tls.certificate_path = $cert | .inbounds[0].tls.key_path = $key' \
         "$file_path" > /tmp/tmp.json && mv /tmp/tmp.json "$file_path"
      
      config_changed=true
      blue "该协议所绑定的 SSL 证书类型已成功切换为: $chosen_cert_type"
      ;;
  esac

  if $config_changed; then
    local inbounds_arr="[]"
    local f
    for f in "$SBFOLDER/conf"/*.json; do
      if [[ -f "$f" ]]; then
        local inb=$(jq '.inbounds[0]' "$f" 2>/dev/null)
        if [[ -n "$inb" && "$inb" != "null" ]]; then
          inbounds_arr=$(echo "$inbounds_arr" | jq --argjson inb "$inb" '. += [$inb]' 2>/dev/null)
        fi
      fi
    done
    
    local target
    if [[ -f "$SBFOLDER/sb.json" ]]; then
      jq --argjson inbs "$inbounds_arr" '.inbounds = $inbs' "$SBFOLDER/sb.json" > "$SBFOLDER/sb.json.tmp" && mv "$SBFOLDER/sb.json.tmp" "$SBFOLDER/sb.json"
    fi

    local clean_js=$(strip_json_comments "$SBFOLDER/sb.json")
    local base_config=$(echo "$clean_js" | jq '.inbounds = []' 2>/dev/null)
    if [[ -n "$base_config" ]]; then
      echo "$base_config" > "$SBFOLDER/config.json"
    fi

    restartsb
    sbshare > /dev/null 2>&1
    done_msg "\n协议配置更新完成并已成功应用！"
  fi
  sleep 2
}

add_protocol() {
  result_vl_vm_hy_tu
  local clean_json=$(strip_json_comments "$SBFOLDER/sb.json")
  
  local proto_names=("VLESS-Reality" "VLESS-WS-TLS" "VLESS-HTTPUpgrade-TLS" "VLESS-H2-TLS" "VLESS-HTTP2-REALITY" "VMess-WS" "VMess-WS-TLS" "VMess-HTTPUpgrade-TLS" "VMess-TCP" "VMess-HTTP" "VMess-QUIC" "VMess-H2-TLS" "Trojan-TLS" "Trojan-WS-TLS" "Trojan-HTTPUpgrade-TLS" "Trojan-H2-TLS" "Shadowsocks" "Hysteria 2" "Tuic-v5" "AnyTLS" "Socks")
  local proto_tags=("vless-reality-sb" "vless-ws-tls-sb" "vless-hu-tls-sb" "vless-h2-tls-sb" "vless-h2-reality-sb" "vmess-ws-sb" "vmess-ws-tls-sb" "vmess-hu-tls-sb" "vmess-tcp-sb" "vmess-http-sb" "vmess-quic-sb" "vmess-h2-tls-sb" "trojan-tls-sb" "trojan-ws-tls-sb" "trojan-hu-tls-sb" "trojan-h2-tls-sb" "shadowsocks-sb" "hy2-sb" "tuic5-sb" "anytls-sb" "socks-sb")
  local proto_vars=("vl_re" "vl_ws_tls" "vl_hu_tls" "vl_h2_tls" "vl_h2_re" "vm_ws" "vm_ws_tls" "vm_hu_tls" "vm_tcp" "vm_http" "vm_quic" "vm_h2_tls" "tr_tls" "tr_ws_tls" "tr_hu_tls" "tr_h2_tls" "ss" "hy2" "tu" "an" "socks")

  local active_vars=()
  local i
  for ((i=0; i<${#proto_names[@]}; i++)); do
    local tag="${proto_tags[$i]}"
    local var="${proto_vars[$i]}"
    if [[ -f "$SBFOLDER/conf/${tag}.json" ]]; then
      eval "use_${var}=true"
      active_vars+=("$var")
    else
      eval "use_${var}=false"
    fi
  done

  echo
  green "请选择要新增的协议（只允许选择 [未安装] 状态的协议，可输入多个数字并用空格分隔，如 1 18 21）："
  green "--- VLESS 组合 ---"
  [[ -f "$SBFOLDER/conf/vless-reality-sb.json" ]] && state="${green}[已安装]${plain}" || state="${yellow}[未安装]${plain}"
  yellow " 1：VLESS-Reality (Vision + TCP) $state"
  [[ -f "$SBFOLDER/conf/vless-ws-tls-sb.json" ]] && state="${green}[已安装]${plain}" || state="${yellow}[未安装]${plain}"
  yellow " 2：VLESS-WS-TLS (VLESS over WebSocket + TLS) $state"
  [[ -f "$SBFOLDER/conf/vless-hu-tls-sb.json" ]] && state="${green}[已安装]${plain}" || state="${yellow}[未安装]${plain}"
  yellow " 3：VLESS-HTTPUpgrade-TLS (VLESS over HTTPUpgrade + TLS) $state"
  [[ -f "$SBFOLDER/conf/vless-h2-tls-sb.json" ]] && state="${green}[已安装]${plain}" || state="${yellow}[未安装]${plain}"
  yellow " 4：VLESS-H2-TLS (VLESS over HTTP/2 + TLS) $state"
  [[ -f "$SBFOLDER/conf/vless-h2-reality-sb.json" ]] && state="${green}[已安装]${plain}" || state="${yellow}[未安装]${plain}"
  yellow " 5：VLESS-HTTP2-REALITY (VLESS over HTTP/2 + REALITY) $state"
  green "--- VMess 组合 ---"
  [[ -f "$SBFOLDER/conf/vmess-ws-sb.json" ]] && state="${green}[已安装]${plain}" || state="${yellow}[未安装]${plain}"
  yellow " 6：VMess-WS (VMess over WebSocket，不启用 TLS) $state"
  [[ -f "$SBFOLDER/conf/vmess-ws-tls-sb.json" ]] && state="${green}[已安装]${plain}" || state="${yellow}[未安装]${plain}"
  yellow " 7：VMess-WS-TLS (VMess over WebSocket + TLS) $state"
  [[ -f "$SBFOLDER/conf/vmess-hu-tls-sb.json" ]] && state="${green}[已安装]${plain}" || state="${yellow}[未安装]${plain}"
  yellow " 8：VMess-HTTPUpgrade-TLS (VMess over HTTPUpgrade + TLS) $state"
  [[ -f "$SBFOLDER/conf/vmess-tcp-sb.json" ]] && state="${green}[已安装]${plain}" || state="${yellow}[未安装]${plain}"
  yellow " 9：VMess-TCP (VMess over TCP，不启用 TLS) $state"
  [[ -f "$SBFOLDER/conf/vmess-http-sb.json" ]] && state="${green}[已安装]${plain}" || state="${yellow}[未安装]${plain}"
  yellow "10：VMess-HTTP (VMess over HTTP，不启用 TLS) $state"
  [[ -f "$SBFOLDER/conf/vmess-quic-sb.json" ]] && state="${green}[已安装]${plain}" || state="${yellow}[未安装]${plain}"
  yellow "11：VMess-QUIC (VMess over QUIC，启用 TLS) $state"
  [[ -f "$SBFOLDER/conf/vmess-h2-tls-sb.json" ]] && state="${green}[已安装]${plain}" || state="${yellow}[未安装]${plain}"
  yellow "12：VMess-H2-TLS (VMess over HTTP/2 + TLS) $state"
  green "--- Trojan 组合 ---"
  [[ -f "$SBFOLDER/conf/trojan-tls-sb.json" ]] && state="${green}[已安装]${plain}" || state="${yellow}[未安装]${plain}"
  yellow "13：Trojan-TLS (Trojan over TCP + TLS) $state"
  [[ -f "$SBFOLDER/conf/trojan-ws-tls-sb.json" ]] && state="${green}[已安装]${plain}" || state="${yellow}[未安装]${plain}"
  yellow "14：Trojan-WS-TLS (Trojan over WebSocket + TLS) $state"
  [[ -f "$SBFOLDER/conf/trojan-hu-tls-sb.json" ]] && state="${green}[已安装]${plain}" || state="${yellow}[未安装]${plain}"
  yellow "15：Trojan-HTTPUpgrade-TLS (Trojan over HTTPUpgrade + TLS) $state"
  [[ -f "$SBFOLDER/conf/trojan-h2-tls-sb.json" ]] && state="${green}[已安装]${plain}" || state="${yellow}[未安装]${plain}"
  yellow "16：Trojan-H2-TLS (Trojan over HTTP/2 + TLS) $state"
  green "--- 其他经典/高速协议 ---"
  [[ -f "$SBFOLDER/conf/shadowsocks-sb.json" ]] && state="${green}[已安装]${plain}" || state="${yellow}[未安装]${plain}"
  yellow "17：Shadowsocks (Shadowsocks 多种加密) $state"
  [[ -f "$SBFOLDER/conf/hy2-sb.json" ]] && state="${green}[已安装]${plain}" || state="${yellow}[未安装]${plain}"
  yellow "18：Hysteria 2 (QUIC/UDP) $state"
  [[ -f "$SBFOLDER/conf/tuic5-sb.json" ]] && state="${green}[已安装]${plain}" || state="${yellow}[未安装]${plain}"
  yellow "19：Tuic-v5 (QUIC/UDP) $state"
  [[ -f "$SBFOLDER/conf/anytls-sb.json" ]] && state="${green}[已安装]${plain}" || state="${yellow}[未安装]${plain}"
  yellow "20：AnyTLS $state"
  [[ -f "$SBFOLDER/conf/socks-sb.json" ]] && state="${green}[已安装]${plain}" || state="${yellow}[未安装]${plain}"
  yellow "21：Socks (Socks5 代理服务) $state"
  echo " 0: 返回上层"
  readp "请选择【0-21】:" select_proto
  if [[ -z "$select_proto" || "$select_proto" == "0" ]]; then
    return
  fi

  read -r -a proto_arr <<< "$select_proto"
  local to_add_vars=()
  local to_add_names=()
  local to_add_tags=()

  for item in "${proto_arr[@]}"; do
    item=$(echo "$item" | xargs)
    local sel_idx=""
    case "$item" in
      1) sel_idx=0 ;;
      2) sel_idx=1 ;;
      3) sel_idx=2 ;;
      4) sel_idx=3 ;;
      5) sel_idx=4 ;;
      6) sel_idx=5 ;;
      7) sel_idx=6 ;;
      8) sel_idx=7 ;;
      9) sel_idx=8 ;;
      10) sel_idx=9 ;;
      11) sel_idx=10 ;;
      12) sel_idx=11 ;;
      13) sel_idx=12 ;;
      14) sel_idx=13 ;;
      15) sel_idx=14 ;;
      16) sel_idx=15 ;;
      17) sel_idx=16 ;;
      18) sel_idx=17 ;;
      19) sel_idx=18 ;;
      20) sel_idx=19 ;;
      21) sel_idx=20 ;;
      *) continue ;;
    esac

    if [[ -n "$sel_idx" ]]; then
      local tag="${proto_tags[$sel_idx]}"
      local name="${proto_names[$sel_idx]}"
      local var="${proto_vars[$sel_idx]}"

      if [[ -f "$SBFOLDER/conf/${tag}.json" ]]; then
        yellow "协议 ${name} 已经安装过，跳过。"
      else
        to_add_vars+=("$var")
        to_add_names+=("$name")
        to_add_tags+=("$tag")
      fi
    fi
  done

  if [[ ${#to_add_vars[@]} -eq 0 ]]; then
    red "未选择任何需要新增的协议，或所选协议均已安装！"
    sleep 2 && add_protocol
    return
  fi

  local need_tls_any=false
  local need_caddy_any=false

  local idx
  for ((idx=0; idx<${#to_add_vars[@]}; idx++)); do
    local sel_var="${to_add_vars[$idx]}"
    local sel_name="${to_add_names[$idx]}"
    local sel_tag="${to_add_tags[$idx]}"

    blue "\n配置协议 [$sel_name]："

    # Get port for new protocol
    local allocated_ports=()
    local tag_p
    for tag_p in "${proto_tags[@]}"; do
      local p_val=$(query_inbound_port "$tag_p")
      [[ -n "$p_val" ]] && allocated_ports+=("$p_val")
    done

    is_port_in_use() {
      local p="$1"
      if [[ -n $(ss -tunlp | grep -w tcp | awk '{print $5}' | sed 's/.*://g' | grep -w "$p") ]] || \
         [[ -n $(ss -tunlp | grep -w udp | awk '{print $5}' | sed 's/.*://g' | grep -w "$p") ]]; then
        return 0
      fi
      local check
      for check in "${allocated_ports[@]}"; do
        if [[ "$check" == "$p" ]]; then
          return 0
        fi
      done
      return 1
    }

    get_random_free_port() {
      local free_port
      while true; do
        free_port=$(shuf -i 10000-65535 -n 1)
        if ! is_port_in_use "$free_port"; then
          allocated_ports+=("$free_port")
          echo "$free_port"
          break
        fi
      done
    }

    get_cdn_port() {
      local is_tls="$1"
      local ports
      if [[ "$is_tls" == "true" ]]; then
        ports=("2053" "2083" "2087" "2096" "8443")
      else
        ports=("8080" "8880" "2052" "2082" "2086" "2095")
      fi
      local p
      local shuffled_ports=($(shuf -e "${ports[@]}"))
      for p in "${shuffled_ports[@]}"; do
        if ! is_port_in_use "$p"; then
          allocated_ports+=("$p")
          echo "$p"
          return 0
        fi
      done
      get_random_free_port
    }

    local port=""
    readp "请设置 ${sel_name} 的端口 (回车自动分配可用端口)：" custom_p
    if [[ -n "$custom_p" ]]; then
      if [[ "$custom_p" -ge 1 && "$custom_p" -le 65535 ]]; then
        if is_port_in_use "$custom_p"; then
          yellow "警告：端口 $custom_p 已被占用！"
          readp "是否继续强制使用该端口？[Y/N] (默认不使用):" force_p
          if [[ "$force_p" =~ ^[Yy]$ ]]; then
            port="$custom_p"
          else
            port=$(get_random_free_port)
            blue "已自动分配可用端口：$port"
          fi
        else
          port="$custom_p"
        fi
      else
        red "输入的端口不合法，将自动分配！"
        port=$(get_random_free_port)
      fi
    else
      if [[ "$sel_var" == "vl_ws_tls" || "$sel_var" == "vl_hu_tls" || "$sel_var" == "vl_h2_tls" || \
            "$sel_var" == "vm_ws_tls" || "$sel_var" == "vm_hu_tls" || "$sel_var" == "vm_h2_tls" || \
            "$sel_var" == "tr_ws_tls" || "$sel_var" == "tr_hu_tls" || "$sel_var" == "tr_h2_tls" ]]; then
        port=$(get_cdn_port "true")
      elif [[ "$sel_var" == "vm_ws" ]]; then
        port=$(get_cdn_port "false")
      else
        port=$(get_random_free_port)
      fi
      blue "已自动分配可用端口：$port"
    fi

    eval "port_${sel_var}=\"$port\""

    get_uuid() {
      cat /proc/sys/kernel/random/uuid 2>/dev/null || cat /proc/sys/kernel/random/uuid
    }
    
    if [[ "$sel_var" == "vl_re" ]]; then
      [[ -z "$uuid_vl_re" ]] && uuid_vl_re=$(get_uuid)
    elif [[ "$sel_var" == "vl_ws_tls" ]]; then
      [[ -z "$uuid_vl_ws" ]] && uuid_vl_ws=$(get_uuid)
    elif [[ "$sel_var" == "vl_hu_tls" ]]; then
      [[ -z "$uuid_vl_hu" ]] && uuid_vl_hu=$(get_uuid)
    elif [[ "$sel_var" == "vm_ws" ]]; then
      [[ -z "$uuid_vm_ws" ]] && uuid_vm_ws=$(get_uuid)
    elif [[ "$sel_var" == "vm_ws_tls" ]]; then
      [[ -z "$uuid_vm_ws_tls" ]] && uuid_vm_ws_tls=$(get_uuid)
    elif [[ "$sel_var" == "vm_hu_tls" ]]; then
      [[ -z "$uuid_vm_hu_tls" ]] && uuid_vm_hu_tls=$(get_uuid)
    elif [[ "$sel_var" == "tr_tls" ]]; then
      [[ -z "$uuid_tr_tls" ]] && uuid_tr_tls=$(get_uuid)
    elif [[ "$sel_var" == "tr_ws_tls" ]]; then
      [[ -z "$uuid_tr_ws_tls" ]] && uuid_tr_ws_tls=$(get_uuid)
    elif [[ "$sel_var" == "tr_hu_tls" ]]; then
      [[ -z "$uuid_tr_hu_tls" ]] && uuid_tr_hu_tls=$(get_uuid)
    elif [[ "$sel_var" == "hy2" ]]; then
      [[ -z "$uuid_hy2" ]] && uuid_hy2=$(get_uuid)
    elif [[ "$sel_var" == "tu" ]]; then
      [[ -z "$uuid_tu" ]] && uuid_tu=$(get_uuid)
    elif [[ "$sel_var" == "an" ]]; then
      [[ -z "$uuid_an" ]] && uuid_an=$(get_uuid)
    elif [[ "$sel_var" == "vm_tcp" ]]; then
      [[ -z "$uuid_vm_tcp" ]] && uuid_vm_tcp=$(get_uuid)
    elif [[ "$sel_var" == "vm_http" ]]; then
      [[ -z "$uuid_vm_http" ]] && uuid_vm_http=$(get_uuid)
    elif [[ "$sel_var" == "vm_quic" ]]; then
      [[ -z "$uuid_vm_quic" ]] && uuid_vm_quic=$(get_uuid)
    elif [[ "$sel_var" == "vm_h2_tls" ]]; then
      [[ -z "$uuid_vm_h2_tls" ]] && uuid_vm_h2_tls=$(get_uuid)
    elif [[ "$sel_var" == "vl_h2_tls" ]]; then
      [[ -z "$uuid_vl_h2" ]] && uuid_vl_h2=$(get_uuid)
    elif [[ "$sel_var" == "tr_h2_tls" ]]; then
      [[ -z "$uuid_tr_h2_tls" ]] && uuid_tr_h2_tls=$(get_uuid)
    elif [[ "$sel_var" == "vl_h2_re" ]]; then
      [[ -z "$uuid_vl_h2_re" ]] && uuid_vl_h2_re=$(get_uuid)
    elif [[ "$sel_var" == "ss" ]]; then
      if [[ -z "$ss_password" ]]; then
        ss_method="2022-blake3-aes-128-gcm"
        ss_password=$("$SBFOLDER/sing-box" generate rand 16 --base64)
      fi
    elif [[ "$sel_var" == "socks" ]]; then
      if [[ -z "$socks_username" ]]; then
        socks_username=$("$SBFOLDER/sing-box" generate uuid)
        socks_password=$("$SBFOLDER/sing-box" generate uuid)
      fi
    fi

    if [[ "$sel_var" == "vl_re" || "$sel_var" == "vl_h2_re" ]]; then
      # 沿用现有 Reality 密钥；私钥或公钥缺失时重新生成一对，避免两者不匹配
      private_key=$(echo "$clean_json" | jq -r 'first(.inbounds[]?.tls.reality.private_key | select(. != null and . != "")) // empty' 2>/dev/null)
      [[ -z "$private_key" ]] && private_key=$(cat "$SBFOLDER/reality_private.key" 2>/dev/null)
      public_key=$(cat "$SBFOLDER/public.key" 2>/dev/null)
      [[ -z "$short_id" ]] && short_id=$(openssl rand -hex 8)
      if [[ -z "$private_key" || -z "$public_key" ]]; then
        local reality_keys=$("$SBFOLDER/sing-box" generate reality-keypair)
        private_key=$(echo "$reality_keys" | awk '/PrivateKey/{print $NF}' | tr -d '"')
        public_key=$(echo "$reality_keys" | awk '/PublicKey/{print $NF}' | tr -d '"')
        echo "$private_key" > "$SBFOLDER/reality_private.key"
        echo "$public_key" > "$SBFOLDER/public.key"
        short_id=$(openssl rand -hex 8)
        init_reality_fps
      fi
      local reality_kex=""
      select_reality_kex "$sel_name"
      set_reality_kex "$sel_var" "$reality_kex"
    fi

    if [[ "$sel_var" == "vl_ws_tls" || "$sel_var" == "vl_hu_tls" || "$sel_var" == "vl_h2_tls" || \
          "$sel_var" == "vm_ws_tls" || "$sel_var" == "vm_hu_tls" || "$sel_var" == "vm_h2_tls" || \
          "$sel_var" == "tr_ws_tls" || "$sel_var" == "tr_hu_tls" || "$sel_var" == "tr_h2_tls" ]]; then
      need_tls_any=true
      need_caddy_any=true
    elif [[ "$sel_var" == "tr_tls" || "$sel_var" == "hy2" || "$sel_var" == "tu" || "$sel_var" == "an" || "$sel_var" == "vm_quic" ]]; then
      need_tls_any=true
    fi
  done

  local has_tls=false
  if [[ -f "/var/Sing-Box-DuolaD/cert.pem" ]]; then
    has_tls=true
  fi

  local caddy_installed=false
  if [[ -f /usr/local/bin/caddy ]]; then
    caddy_installed=true
  fi

  # 443 被其他程序占用时不使用 Caddy，新增的协议改为直连
  if $need_caddy_any; then
    local new_mode="caddy"
    if port_443_taken; then
      yellow "\n检测到端口 443 已被其他程序占用，新增的协议将直连 Sing-Box。"
      need_caddy_any=false
      new_mode="direct"
    fi
    # 先记下已有协议的传输模式，否则安装 Caddy 后无法区分
    repair_proto_modes
    local tag_a
    for tag_a in "${to_add_tags[@]}"; do
      [[ " ${CADDY_PROTO_TAGS[*]} " == *" $tag_a "* ]] && set_proto_mode "$tag_a" "$new_mode"
    done
  fi

  if $need_tls_any && ! $has_tls; then
    blue "\n新增的协议需要配置 SSL 证书。"
    if $need_caddy_any; then
      use_caddy="true"
      inscertificate
      caddyservice
    else
      use_caddy="false"
      inscertificate
    fi
  elif $need_caddy_any && { ! $caddy_installed || ! caddy_running; }; then
    # 沿用已有的证书，不重新生成，否则之前导出的指纹会失效
    $caddy_installed || blue "\n检测到新增协议需要使用 443 Caddy 反代，但当前未安装 Caddy。正在安装配置 Caddy..."
    use_caddy="true"
    caddyservice
  fi

  # Caddy 没有装上时改为直连，节点仍可使用
  if $need_caddy_any && [[ ! -f /usr/local/bin/caddy ]]; then
    yellow "没有安装 Caddy，新增的协议将直连 Sing-Box，之后可以在【修改现有协议配置】中切换到反代"
    for tag_a in "${to_add_tags[@]}"; do
      [[ " ${CADDY_PROTO_TAGS[*]} " == *" $tag_a "* ]] && set_proto_mode "$tag_a" "direct"
    done
  fi

  local v_add
  for v_add in "${to_add_vars[@]}"; do
    eval "use_${v_add}=true"
  done
  
  inssbjsonser
  restartsb
  
  sbshare > /dev/null 2>&1
  
  done_msg "\n所选协议已成功新增并启动！"
  sleep 2
}

delete_protocol() {
  result_vl_vm_hy_tu
  local clean_json=$(strip_json_comments "$SBFOLDER/sb.json")

  local proto_names=("VLESS-Reality" "VLESS-WS-TLS" "VLESS-HTTPUpgrade-TLS" "VLESS-H2-TLS" "VLESS-HTTP2-REALITY" "VMess-WS" "VMess-WS-TLS" "VMess-HTTPUpgrade-TLS" "VMess-TCP" "VMess-HTTP" "VMess-QUIC" "VMess-H2-TLS" "Trojan-TLS" "Trojan-WS-TLS" "Trojan-HTTPUpgrade-TLS" "Trojan-H2-TLS" "Shadowsocks" "Hysteria 2" "Tuic-v5" "AnyTLS" "Socks")
  local proto_tags=("vless-reality-sb" "vless-ws-tls-sb" "vless-hu-tls-sb" "vless-h2-tls-sb" "vless-h2-reality-sb" "vmess-ws-sb" "vmess-ws-tls-sb" "vmess-hu-tls-sb" "vmess-tcp-sb" "vmess-http-sb" "vmess-quic-sb" "vmess-h2-tls-sb" "trojan-tls-sb" "trojan-ws-tls-sb" "trojan-hu-tls-sb" "trojan-h2-tls-sb" "shadowsocks-sb" "hy2-sb" "tuic5-sb" "anytls-sb" "socks-sb")
  local proto_vars=("vl_re" "vl_ws_tls" "vl_hu_tls" "vl_h2_tls" "vl_h2_re" "vm_ws" "vm_ws_tls" "vm_hu_tls" "vm_tcp" "vm_http" "vm_quic" "vm_h2_tls" "tr_tls" "tr_ws_tls" "tr_hu_tls" "tr_h2_tls" "ss" "hy2" "tu" "an" "socks")

  local active_names=()
  local active_tags=()
  local active_vars=()
  
  local i
  for ((i=0; i<${#proto_names[@]}; i++)); do
    local tag="${proto_tags[$i]}"
    local var="${proto_vars[$i]}"
    if [[ -f "$SBFOLDER/conf/${tag}.json" ]]; then
      active_names+=("${proto_names[$i]}")
      active_tags+=("$tag")
      active_vars+=("$var")
    fi
  done

  if [[ ${#active_names[@]} -eq 0 ]]; then
    red "当前没有安装任何协议，无法删除！" && sleep 2
    return
  fi

  echo
  green "请选择要删除的协议（可选择以下列表中已安装的协议，用空格分隔，如 1 2）："
  for ((i=0; i<${#active_names[@]}; i++)); do
    echo -e "$((i+1)): ${active_names[$i]}"
  done
  echo "0: 返回上层"
  readp "请选择【0-${#active_names[@]}】:" choice_str
  if [[ -z "$choice_str" || "$choice_str" == "0" ]]; then
    return
  fi

  read -r -a del_arr <<< "$choice_str"
  local to_del_tags=()
  local to_del_vars=()
  local to_del_names=()

  for item in "${del_arr[@]}"; do
    item=$(echo "$item" | xargs)
    if [[ "$item" -ge 1 && "$item" -le ${#active_names[@]} ]]; then
      local idx=$((item-1))
      to_del_tags+=("${active_tags[$idx]}")
      to_del_vars+=("${active_vars[$idx]}")
      to_del_names+=("${active_names[$idx]}")
    fi
  done

  if [[ ${#to_del_vars[@]} -eq 0 ]]; then
    red "选择无效！" && sleep 2 && delete_protocol
    return
  fi

  if [[ ${#to_del_vars[@]} -ge ${#active_names[@]} ]]; then
    red "不能删除全部运行中的协议。必须保留至少一个协议运行！"
    yellow "如需彻底清除，请退出并使用主菜单2进行删除卸载。"
    sleep 3
    return
  fi

  green "\n确认删除以下协议吗？"
  for name in "${to_del_names[@]}"; do
    yellow " - $name"
  done
  readp "确认删除？[Y/N] (默认不删除):" confirm_del
  if [[ ! "$confirm_del" =~ ^[Yy]$ ]]; then
    return
  fi

  for tag in "${to_del_tags[@]}"; do
    rm -f "$SBFOLDER/conf/${tag}.json"
  done

  local remaining_vars=()
  for ((i=0; i<${#proto_names[@]}; i++)); do
    local tag_check="${proto_tags[$i]}"
    local var_check="${proto_vars[$i]}"
    if [[ -f "$SBFOLDER/conf/${tag_check}.json" ]]; then
      eval "use_${var_check}=true"
      remaining_vars+=("$var_check")
    else
      eval "use_${var_check}=false"
    fi
  done

  local caddy_active=false
  if systemctl is-active --quiet caddy 2>/dev/null || rc-service caddy status 2>/dev/null | grep -q "started"; then
    caddy_active=true
  fi

  local has_caddy_remaining=false
  # 直连协议不需要 Caddy
  has_caddy_proto && has_caddy_remaining=true

  local has_tls_remaining=false
  for var_item in "${remaining_vars[@]}"; do
    if [[ "$var_item" == "vl_ws_tls" || "$var_item" == "vl_hu_tls" || "$var_item" == "vl_h2_tls" || \
          "$var_item" == "vm_ws_tls" || "$var_item" == "vm_hu_tls" || "$var_item" == "vm_h2_tls" || \
          "$var_item" == "tr_ws_tls" || "$var_item" == "tr_hu_tls" || "$var_item" == "tr_h2_tls" || \
          "$var_item" == "tr_tls" || "$var_item" == "hy2" || "$var_item" == "tu" || "$var_item" == "an" || "$var_item" == "vm_quic" ]]; then
      has_tls_remaining=true
    fi
  done

  if $caddy_active && ! $has_caddy_remaining; then
    echo
    yellow "检测到删除后已无任何协议需要使用 443 Caddy 反代。"
    readp "是否需要自动关闭并完全卸载 Caddy？[Y/N] (默认卸载):" uninstall_caddy
    if [[ -z "$uninstall_caddy" || "$uninstall_caddy" =~ ^[Yy]$ ]]; then
      blue "正在卸载 Caddy..."
      if command -v apk >/dev/null 2>&1; then
        rc-service caddy stop 2>/dev/null
        rc-update del caddy default 2>/dev/null
        rm -f /etc/init.d/caddy
      else
        systemctl stop caddy 2>/dev/null
        systemctl disable caddy 2>/dev/null
        rm -f /etc/systemd/system/caddy.service
        systemctl daemon-reload
      fi
      rm -f /usr/local/bin/caddy
      rm -rf /etc/caddy
      blue "Caddy 卸载完成"
      use_caddy="false"
    fi
  fi

  if ! $has_tls_remaining; then
    echo
    yellow "检测到删除后已无任何协议使用 SSL 证书。"
    readp "是否删除已有的 SSL 证书？[Y/N] (默认不删除):" del_certs
    if [[ "$del_certs" =~ ^[Yy]$ ]]; then
      blue "正在清理 SSL 证书..."
      # 只删除证书相关文件，该目录同时存放 sing-box 内核与全部配置，不可整个删除
      rm -f "$SBFOLDER"/{cert.pem,private.key,ca.pem,cert_type.log,domain.log,proto_certs.log}
      rm -f "$SBFOLDER"/{self,ip,domain}_{cert.pem,private.key}
      if command -v ~/.acme.sh/acme.sh &>/dev/null; then
        readp "是否同时彻底卸载 acme.sh 证书申请工具？[Y/N] (默认不删除):" del_acme
        if [[ "$del_acme" =~ ^[Yy]$ ]]; then
          ~/.acme.sh/acme.sh --uninstall >/dev/null 2>&1
          rm -rf ~/.acme.sh
          blue "acme.sh 卸载完成"
        fi
      fi
      blue "SSL 证书清理完成"
    fi
  fi

  inssbjsonser
  restartsb

  sbshare > /dev/null 2>&1

  blue "\n所选协议已成功删除！"
  sleep 2
}

# --- Warp / Psiphon Multi-Instance Storage & Utilities ---
WARP_INST_FILE="$SBFOLDER/warp_instances.conf"
DNS_SNI_INST_FILE="$SBFOLDER/dns_sni_instances.conf"
SS_INST_FILE="$SBFOLDER/ss_instances.conf"
WG_INST_FILE="$SBFOLDER/wg_instances.conf"
SOCKS5_INST_FILE="$SBFOLDER/socks5_instances.conf"
# 存在即表示 cloudflare-mesh 由本脚本安装；内容为本脚本新建的软件源与公钥文件，每行一个路径
WARP_CLI_MARK="$SBFOLDER/warp_cli_installed"

# 记录即将新建的软件源文件；原本就存在的文件不记录，卸载时也不会删除
mark_warp_cli_files() {
  local f
  touch "$WARP_CLI_MARK"
  for f in "$@"; do
    [ -e "$f" ] || echo "$f" >> "$WARP_CLI_MARK"
  done
}

remove_warp_cli_files() {
  local f
  [ -f "$WARP_CLI_MARK" ] || return
  while read -r f; do
    [ -n "$f" ] && rm -f "$f"
  done < "$WARP_CLI_MARK"
  rm -f "$WARP_CLI_MARK"
}

# 停用 WARP-cli；仅当 cloudflare-mesh 由本脚本安装时才注销设备并移除软件包，用户自行安装的保持原样
uninstall_warp_cli() {
  command -v warp-cli >/dev/null 2>&1 || return
  timeout 30 warp-cli --accept-tos disconnect >/dev/null 2>&1

  local pkg_mgr=""
  if [ -f "$WARP_CLI_MARK" ]; then
    if dpkg -s cloudflare-mesh >/dev/null 2>&1; then
      pkg_mgr="apt"
    elif rpm -q cloudflare-mesh >/dev/null 2>&1; then
      pkg_mgr="dnf"
    fi
  fi
  if [ -n "$pkg_mgr" ]; then
    green "正在注销 WARP 设备并卸载 cloudflare-mesh..."
    timeout 30 warp-cli --accept-tos registration delete >/dev/null 2>&1 || yellow "WARP 设备注销失败，继续卸载。"
  fi

  if pidof systemd >/dev/null 2>&1; then
    systemctl stop warp-svc >/dev/null 2>&1
    systemctl disable warp-svc >/dev/null 2>&1
  elif command -v rc-service >/dev/null 2>&1; then
    rc-service warp-svc stop >/dev/null 2>&1
    rc-update del warp-svc default >/dev/null 2>&1
  fi
  [ -z "$pkg_mgr" ] && return

  # 不做 autoremove，避免误删系统中其他无关软件包
  if [ "$pkg_mgr" = "apt" ]; then
    DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=120 purge -y cloudflare-mesh >/dev/null
  else
    dnf remove -y --noautoremove cloudflare-mesh >/dev/null
  fi
  if command -v warp-cli >/dev/null 2>&1; then
    red "cloudflare-mesh 卸载失败，请手动移除。"
    return 1
  fi
  remove_warp_cli_files
  rm -rf /var/lib/cloudflare-warp /var/log/cloudflare-warp
}

# --- 本地代理实例的守护服务 (Usque / Psiphon / Psiphon + WARP) ---
# 每个实例对应一个 sb-proxy-<端口> 服务：崩溃自动重启、开机自启，日志由系统记录
proxy_service_exists() {
  [ -f "/etc/systemd/system/sb-proxy-$1.service" ] || [ -f "/etc/init.d/sb-proxy-$1" ]
}

# 输出实例的启动脚本，参数与 install_proxy_service 相同
proxy_run_script() {
  local port="$1" type="$2" country="$3"
  local dir="$SBFOLDER/warp_inst_${port}"
  local usque_cmd="/usr/local/bin/usque socks -c $SBFOLDER/usque_${port}.json -b 127.0.0.1 -p $port"
  local vwarp_opts="--cfon --country $country \$ip_flag --endpoint 162.159.192.1:2408 --cache-dir $dir"
  # 默认断线后要等有流量才重连，且会丢掉触发重连的第一个数据包；加上此参数则立即重连
  # 旧版 Usque 没有此参数，直接加上会无法启动
  if [ "$type" != "psiphon" ] && grep -q -- '--always-reconnect' <<< "$(/usr/local/bin/usque socks --help 2>&1)"; then
    usque_cmd+=" --always-reconnect"
  fi

  echo '#!/bin/bash'
  echo '# 由 Sing-Box 脚本自动生成，请勿手动修改'
  echo "cd $dir || exit 1"
  echo 'ip_flag=-4; ip -4 route show default 2>/dev/null | grep -q . || ip_flag=-6'
  case "$type" in
    usque) echo "exec $usque_cmd" ;;
    psiphon) echo "exec $SBFOLDER/warp-plus -b 127.0.0.1:$port $vwarp_opts" ;;
    chain)
      local vwarp_p gost_p
      read -r vwarp_p gost_p < "$dir/ports.conf"
      local gost_listen="-L tcp://127.0.0.1:$gost_p/162.159.198.2:443"
      [ -e /proc/net/if_inet6 ] && gost_listen+=" -L tcp://[::1]:$gost_p/162.159.198.2:443"
      # 三个进程任意一个退出，就整组退出并由服务管理器重新拉起
      cat <<EOF
trap 'kill \$(jobs -p) 2>/dev/null; wait; exit 0' TERM INT
$SBFOLDER/warp-plus -b 127.0.0.1:$vwarp_p $vwarp_opts &
vwarp_pid=\$!
ready=0
for ((i = 0; i < 90; i++)); do
  (exec 3<>/dev/tcp/127.0.0.1/$vwarp_p) 2>/dev/null && ready=1 && break
  kill -0 \$vwarp_pid 2>/dev/null || break
  sleep 1
done
if [ \$ready = 1 ]; then
  /usr/local/bin/gost $gost_listen -F socks5://127.0.0.1:$vwarp_p &
  sleep 1
  $usque_cmd --http2 --connect-port $gost_p &
  wait -n
fi
kill \$(jobs -p) 2>/dev/null
wait
exit 1
EOF
      ;;
  esac
}

# 用法: install_proxy_service <端口> <usque|psiphon|chain> <国家代码>
# chain 类型需先写好 ports.conf (vwarp 端口 与 gost 端口)
install_proxy_service() {
  local port="$1" type="$2" country="$3"
  local dir="$SBFOLDER/warp_inst_${port}"
  mkdir -p "$dir"
  rm -f "$dir/pids.conf"
  proxy_run_script "$port" "$type" "$country" > "$dir/run.sh"
  chmod 700 "$dir/run.sh"

  if command -v apk >/dev/null 2>&1; then
    cat > "/etc/init.d/sb-proxy-$port" <<EOF
#!/sbin/openrc-run
description="Sing-Box local proxy $type ($port)"
supervisor=supervise-daemon
command="/bin/bash"
command_args="$dir/run.sh"
respawn_delay=5
respawn_max=0
output_log="$dir/run.log"
error_log="$dir/run.log"
depend() {
  need net
}
start_pre() {
  : > "$dir/run.log"
}
EOF
    chmod +x "/etc/init.d/sb-proxy-$port"
    rc-update add "sb-proxy-$port" default >/dev/null 2>&1
    rc-service "sb-proxy-$port" restart >/dev/null 2>&1
  else
    cat > "/etc/systemd/system/sb-proxy-$port.service" <<EOF
[Unit]
Description=Sing-Box local proxy $type ($port)
Wants=network-online.target
After=network-online.target
StartLimitIntervalSec=0
[Service]
ExecStart=/bin/bash $dir/run.sh
Restart=always
RestartSec=5
TimeoutStopSec=10
LimitNOFILE=1048576
[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
    systemctl enable "sb-proxy-$port" >/dev/null 2>&1
    systemctl restart "sb-proxy-$port"
  fi
}

remove_proxy_service() {
  local name="sb-proxy-$1"
  if [ -f "/etc/systemd/system/$name.service" ]; then
    systemctl disable --now "$name" >/dev/null 2>&1
    rm -f "/etc/systemd/system/$name.service"
    systemctl daemon-reload
    systemctl reset-failed "$name" >/dev/null 2>&1
  fi
  if [ -f "/etc/init.d/$name" ]; then
    rc-service "$name" stop >/dev/null 2>&1
    rc-update del "$name" default >/dev/null 2>&1
    rm -f "/etc/init.d/$name"
  fi
}

remove_all_proxy_services() {
  local f
  for f in /etc/systemd/system/sb-proxy-[0-9]*.service /etc/init.d/sb-proxy-[0-9]*; do
    [ -e "$f" ] || continue
    f=${f##*/sb-proxy-}
    remove_proxy_service "${f%.service}"
  done
}

# 停止旧版脚本用 nohup 启动的进程。PID 在重启后可能已属于其他程序，因此只按进程名加启动参数匹配
# 用法: stop_legacy_proxy <端口...>；不带参数时匹配所有使用本脚本目录的进程
stop_legacy_proxy() {
  local pid args p pids=""
  for pid in $(pgrep -x 'usque|warp-plus|gost|sbwpph' 2>/dev/null); do
    args=" $(tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null) "
    if [ $# -eq 0 ]; then
      [[ "$args" == *"$SBFOLDER/"* ]] && pids+=" $pid"
      continue
    fi
    for p in "$@"; do
      [[ "$args" == *"127.0.0.1:$p "* || "$args" == *"127.0.0.1:$p/"* || "$args" == *" -p $p "* ]] && pids+=" $pid" && break
    done
  done
  [ -z "$pids" ] && return
  kill $pids 2>/dev/null
  sleep 2
  kill -9 $pids 2>/dev/null
}

# 写入一条出栈记录并应用到 sing-box。重复标签或无效配置会让 sing-box 整个无法启动，
# 因此先查重，再用 sing-box check 校验，不通过则还原，不影响正在运行的服务
# 用法: commit_outbound <实例文件> <标签> <记录>
commit_outbound() {
  local file="$1" tag="$2" line="$3" out
  init_warp_instances_db
  if grep -qsF "|${tag}|" "$WARP_INST_FILE" "$DNS_SNI_INST_FILE" "$SS_INST_FILE" "$WG_INST_FILE" "$SOCKS5_INST_FILE"; then
    red "出栈 [$tag] 已存在，请先删除原有出栈再重新添加。"
    return 1
  fi
  cp -p "$SBFOLDER/sb.json" "$SBFOLDER/sb.json.rollback"
  cp -p "$file" "$file.rollback"
  echo "$line" >> "$file"
  rebuild_singbox_outbounds
  if ! out=$("$SBFOLDER/sing-box" check -c "$SBFOLDER/sb.json" 2>&1); then
    mv -f "$SBFOLDER/sb.json.rollback" "$SBFOLDER/sb.json"
    mv -f "$file.rollback" "$file"
    red "Sing-box 配置检查未通过，已还原，未添加该出栈：$(tail -n 1 <<< "$out")"
    return 1
  fi
  rm -f "$SBFOLDER/sb.json.rollback" "$file.rollback"
  restartsb
}

# 清理旧版脚本写入的重复记录 (同一标签只保留第一条)，恢复因此无法启动的 sing-box
# SNI 记录重复不影响启动，且可能各自绑定了不同域名，因此保留
dedupe_outbounds() {
  local item file col changed=""
  for item in "$WARP_INST_FILE:4" "$DNS_SNI_INST_FILE:5" "$SS_INST_FILE:5" "$WG_INST_FILE:7" "$SOCKS5_INST_FILE:5"; do
    file="${item%:*}" col="${item##*:}"
    [ -s "$file" ] || continue
    awk -F'|' -v c="$col" '$1 == "sni" || $c == "" || !seen[$c]++' "$file" > "$file.tmp"
    if cmp -s "$file" "$file.tmp"; then
      rm -f "$file.tmp"
    else
      cat "$file.tmp" > "$file"
      rm -f "$file.tmp"
      changed=1
    fi
  done
  [ -z "$changed" ] && return
  yellow "检测到重复的出栈记录，正在清理并重启 Sing-box..."
  rebuild_singbox_outbounds
  restartsb
}

# 将旧版 nohup 实例转为守护服务，并更新已有服务的启动参数；端口、账户与分流规则保持不变
migrate_proxy_instances() {
  [ -s "$WARP_INST_FILE" ] || return
  local port type country tag status dir missing
  while IFS='|' read -r port type country tag status <&3; do
    [[ "$type" =~ ^(usque|psiphon|chain)$ ]] || continue
    dir="$SBFOLDER/warp_inst_${port}"
    missing=""
    [[ "$type" != "psiphon" && ( ! -x /usr/local/bin/usque || ! -s "$SBFOLDER/usque_${port}.json" ) ]] && missing=1
    [[ "$type" != "usque" && ! -x "$SBFOLDER/warp-plus" ]] && missing=1
    [[ "$type" == "chain" && ( ! -x /usr/local/bin/gost || ! -s "$dir/ports.conf" ) ]] && missing=1
    if proxy_service_exists "$port"; then
      [ -n "$missing" ] && continue
      proxy_run_script "$port" "$type" "$country" | cmp -s - "$dir/run.sh" && continue
      green "正在更新代理实例 [$tag] 的启动参数..."
      install_proxy_service "$port" "$type" "$country"
      continue
    fi
    if [ -n "$missing" ]; then
      red "代理实例 [$tag] 缺少内核或配置文件，无法恢复，请删除后重新创建。"
      sleep 2
      continue
    fi
    green "正在将代理实例 [$tag] 转为守护服务..."
    stop_legacy_proxy "$port" $(cat "$dir/ports.conf" 2>/dev/null)
    install_proxy_service "$port" "$type" "$country"
  done 3< "$WARP_INST_FILE"
}

# --- 本地代理实例与内置 WARP 出口的健康检查 (sb-health 服务) ---
# 每分钟通过每个实例实际访问一次网络，连续失败才重启该实例；服务器本身断网时只记录，不重启
# 内置 WARP 出口每半分钟检测一次。它运行在 sing-box 内部，只能重启 sing-box 来重建连接，因此会限制重启频率
# 状态文件 proxy_health/<端口|warp-out>: 状态(ok|bad|offline)|连续失败次数|已重启次数|本状态开始时间
HEALTH_DIR="$SBFOLDER/proxy_health"
HEALTH_LOG="$SBFOLDER/proxy_health.log"

health_script() {
  cat <<'EOF'
#!/bin/bash
# 由 Sing-Box 脚本自动生成，请勿手动修改
base="$1"
conf="$base/warp_instances.conf" dir="$base/proxy_health" log="$base/proxy_health.log"
warp_conf="$base/conf/warp-health.json"
umask 077
mkdir -p "$dir"

event() { echo "$(date '+%m-%d %H:%M') [$1] $2" >> "$log"; }

# 使用 IP 直接访问，避免把 DNS 故障误判为代理故障；两个目标都失败才算不通
probe() {
  if [ "$1" = warp-out ]; then
    probe_warp
    return
  fi
  curl -sm8 -o /dev/null -x "socks5://127.0.0.1:$1" https://1.1.1.1/cdn-cgi/trace ||
    curl -sm8 -o /dev/null -x "socks5://127.0.0.1:$1" https://8.8.8.8/
}

# 通过 sing-box 的本机接口检测正在使用的 WARP 连接；接口无响应 (如 sing-box 已停止) 时返回 2，不作判断
probe_warp() {
  local addr secret url code
  addr=$(jq -r '.experimental.clash_api.external_controller // empty' "$warp_conf" 2>/dev/null)
  secret=$(jq -r '.experimental.clash_api.secret // empty' "$warp_conf" 2>/dev/null)
  [ -n "$addr" ] || return 2
  for url in https://1.1.1.1/cdn-cgi/trace https://8.8.8.8/; do
    code=$(curl -sm8 --noproxy '*' -o /dev/null -w '%{http_code}' -H "Authorization: Bearer $secret" \
      "http://$addr/proxies/warp-out/delay?timeout=5000&url=$url")
    case "$code" in
      200) return 0 ;;
      503|504) ;;
      *) return 2 ;;
    esac
  done
  return 1
}

# 依次更换 WARP 官方对端的地址与端口；用户自定义的对端或端口保持不变
# 官方域名先换成固定 IP，避开域名解析故障；之后每个端口依次尝试 IPv4 和 IPv6 (只用服务器可用的)
rotate_warp_peer() {
  local v4=162.159.192.1 v6=2606:4700:d0::a29f:c001 has_v4="" has_v6=""
  local addr port new_addr new_port f
  read -r addr port < <(jq -r '.endpoints[]? | select(.tag == "warp-out") | "\(.peers[0].address) \(.peers[0].port)"' "$base/config.json" 2>/dev/null)
  case "$addr" in
    engage.cloudflareclient.com|"$v4"|"$v6") ;;
    *) return ;;
  esac
  case "$port" in
    2408) new_port=4500 ;;
    4500) new_port=500 ;;
    500) new_port=1701 ;;
    1701) new_port=2408 ;;
    *) return ;;
  esac
  curl -4sm5 -o /dev/null https://1.1.1.1/cdn-cgi/trace && has_v4=1
  curl -6sm5 -o /dev/null 'https://[2606:4700:4700::1111]/cdn-cgi/trace' && has_v6=1
  new_addr="$addr"
  if [ "$addr" = "$v4" ] && [ -n "$has_v6" ]; then
    new_addr="$v6"
    # 同一端口还没试过 IPv6，先不换端口
    [ -n "$has_v4" ] && new_port="$port"
  elif [ -n "$has_v4" ]; then
    new_addr="$v4"
  elif [ -n "$has_v6" ]; then
    new_addr="$v6"
  fi
  for f in config.json config10.json config11.json sb.json; do
    [ -f "$base/$f" ] || continue
    if jq --arg a "$new_addr" --argjson p "$new_port" '(.endpoints[]? | select(.tag == "warp-out") | .peers[0]) |= (.address = $a | .port = $p)' "$base/$f" > "$base/$f.tmp" 2>/dev/null; then
      mv -f "$base/$f.tmp" "$base/$f"
    else
      rm -f "$base/$f.tmp"
    fi
  done
  event "$1" "对端已由 $addr 端口 $port 改为 $new_addr 端口 $new_port"
}

server_online() {
  curl -sm5 -o /dev/null https://1.1.1.1/cdn-cgi/trace || curl -sm5 -o /dev/null https://8.8.8.8/ ||
    curl -sm5 -o /dev/null 'https://[2606:4700:4700::1111]/cdn-cgi/trace'
}

restart_instance() {
  if [ "$2" = "warp-out" ]; then
    if [ -f /etc/init.d/sing-box ]; then
      rc-service sing-box restart
    else
      systemctl restart sing-box
    fi
  elif [ "$2" = "warp-cli" ]; then
    systemctl restart warp-svc
  elif [ -f "/etc/systemd/system/sb-proxy-$1.service" ]; then
    systemctl restart "sb-proxy-$1"
  elif [ -f "/etc/init.d/sb-proxy-$1" ]; then
    rc-service "sb-proxy-$1" restart
  else
    return 1
  fi >/dev/null 2>&1
}

check_instance() {
  local port="$1" type="$2" tag="$3" now state="" fails restarts since need result
  now=$(date +%s)
  [ -f "$dir/$port" ] && IFS='|' read -r state fails restarts since < "$dir/$port"
  state=${state:-ok} fails=${fails:-0} restarts=${restarts:-0} since=${since:-$now}

  probe "$port"
  result=$?
  [ "$result" = 2 ] && [ "$type" = warp-out ] && return
  if [ "$result" = 0 ]; then
    now=$(date +%s)
    if [ "$state" != ok ]; then
      event "$tag" "已恢复连接，中断约 $(((now - since + 59) / 60)) 分钟"
      since=$now
    fi
    state=ok fails=0 restarts=0
  elif ! server_online; then
    if [ "$state" != offline ]; then
      event "$tag" "服务器本身断网，等待网络恢复"
      [ "$state" = ok ] && since=$now
    fi
    state=offline fails=0
  else
    [ "$state" = ok ] && since=$now && event "$tag" "连接异常"
    state=bad fails=$((fails + 1))
    # 连续 3 次不通就重启；重启 3 次仍未恢复则放慢到每 10 次一次
    need=3
    [ "$restarts" -ge 3 ] && need=10
    # 重启 sing-box 会中断所有连接：WARP 出口重启 3 次仍未恢复后，约 20 分钟才再试一次
    [ "$type" = warp-out ] && [ "$restarts" -ge 3 ] && need=30
    # 前两次只换一条新连接，仍不通再换官方对端的地址与端口
    [ "$type" = warp-out ] && [ "$fails" -ge "$need" ] && [ "$restarts" -ge 2 ] && rotate_warp_peer "$tag"
    if [ "$fails" -ge "$need" ] && restart_instance "$port" "$type"; then
      fails=0 restarts=$((restarts + 1))
      event "$tag" "连续 $need 次不通，已自动重启 (第 $restarts 次)"
    fi
  fi

  # 检测期间实例可能已被删除
  if [ "$type" = warp-out ]; then
    [ -f "$warp_conf" ] || return
  else
    grep -q "^$port|" "$conf" 2>/dev/null || return
  fi
  echo "$state|$fails|$restarts|$since" > "$dir/$port.tmp" && mv -f "$dir/$port.tmp" "$dir/$port"
}

# 开机后先给代理留出连接时间
[ "$(cut -d. -f1 /proc/uptime)" -lt 60 ] && sleep 30
tick=0
while true; do
  [ -f "$warp_conf" ] && check_instance warp-out warp-out "内置 WARP 出口" &
  if [ $((tick++ % 2)) = 0 ] && [ -f "$conf" ]; then
    while IFS='|' read -r port type _ tag _; do
      [ -n "$port" ] && check_instance "$port" "$type" "$tag" &
    done < "$conf"
  fi
  wait
  for f in "$dir"/*; do
    if [ "${f##*/}" = warp-out ]; then
      [ -f "$warp_conf" ] || rm -f "$f"
      continue
    fi
    [ -f "$f" ] && ! grep -q "^${f##*/}|" "$conf" && rm -f "$f"
  done
  [ "$(wc -l < "$log" 2>/dev/null || echo 0)" -gt 300 ] && tail -n 200 "$log" > "$log.tmp" && mv -f "$log.tmp" "$log"
  sleep 30
done
EOF
}

remove_health_service() {
  if [ -f /etc/systemd/system/sb-health.service ]; then
    systemctl disable --now sb-health >/dev/null 2>&1
    rm -f /etc/systemd/system/sb-health.service
    systemctl daemon-reload
  fi
  if [ -f /etc/init.d/sb-health ]; then
    rc-service sb-health stop >/dev/null 2>&1
    rc-update del sb-health default >/dev/null 2>&1
    rm -f /etc/init.d/sb-health
  fi
  rm -rf "$HEALTH_DIR" "$HEALTH_LOG" "$SBFOLDER/proxy_health.sh"
}

# 有本地代理实例或使用内置 WARP 出口时确保健康检查正在运行，都没有时移除；脚本更新后会自动换上新版检查程序
sync_health_service() {
  if [ ! -s "$WARP_INST_FILE" ] && [ ! -f "$WARP_HEALTH_CONF" ]; then
    remove_health_service
    return
  fi
  local script="$SBFOLDER/proxy_health.sh"
  if health_script | cmp -s - "$script"; then
    systemctl is-active --quiet sb-health 2>/dev/null && return
    [ -f /etc/init.d/sb-health ] && rc-service sb-health status >/dev/null 2>&1 && return
  fi
  health_script > "$script"
  chmod 700 "$script"

  if command -v apk >/dev/null 2>&1; then
    cat > /etc/init.d/sb-health <<EOF
#!/sbin/openrc-run
description="Sing-Box local proxy health check"
supervisor=supervise-daemon
command="/bin/bash"
command_args="$script $SBFOLDER"
respawn_delay=5
respawn_max=0
depend() {
  need net
}
EOF
    chmod +x /etc/init.d/sb-health
    rc-update add sb-health default >/dev/null 2>&1
    rc-service sb-health restart >/dev/null 2>&1
  else
    cat > /etc/systemd/system/sb-health.service <<EOF
[Unit]
Description=Sing-Box local proxy health check
After=network-online.target
Wants=network-online.target
[Service]
ExecStart=/bin/bash $script $SBFOLDER
Restart=always
RestartSec=5
[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
    systemctl enable sb-health >/dev/null 2>&1
    systemctl restart sb-health
  fi
}

# 旧版本升级后，为已在使用的内置 WARP 出口补上检测接口 (需要重启一次 sing-box)
migrate_warp_health() {
  [ -f "$WARP_HEALTH_CONF" ] && return
  systemctl is-active --quiet sing-box 2>/dev/null || rc-service sing-box status >/dev/null 2>&1 || return
  [ -n "$(warp_health_config "$(strip_json_comments "$SBFOLDER/sb.json")")" ] || return
  yellow "正在为内置 WARP 出口启用断线检测，需要重启一次 Sing-box..."
  restartsb
}

# 读取本地代理实例或内置 WARP 出口 (warp-out) 的真实状态，写入 PROXY_STATE (含颜色) 与 PROXY_BAD (1 为异常)
get_proxy_state() {
  local port="$1" type="$2" running=1 state fails restarts since
  PROXY_BAD=1
  if [ "$type" = "warp-cli" ]; then
    systemctl is-active --quiet warp-svc 2>/dev/null || running=0
  elif [ -f "/etc/init.d/sb-proxy-$port" ]; then
    rc-service "sb-proxy-$port" status >/dev/null 2>&1 || running=0
  elif [[ "$type" =~ ^(usque|psiphon|chain)$ ]]; then
    systemctl is-active --quiet "sb-proxy-$port" 2>/dev/null || running=0
  fi
  if [ "$running" = 0 ]; then
    PROXY_STATE="${red}已停止${plain}"
    return
  fi
  # 超过 5 分钟没有更新的结果已不可信
  if [ ! -f "$HEALTH_DIR/$port" ] || [ $(($(date +%s) - $(stat -c %Y "$HEALTH_DIR/$port"))) -gt 300 ]; then
    PROXY_STATE="${yellow}检测中${plain}"
    PROXY_BAD=0
    return
  fi
  IFS='|' read -r state fails restarts since < "$HEALTH_DIR/$port"
  case "$state" in
    ok) PROXY_STATE="${green}正常${plain}"; PROXY_BAD=0 ;;
    offline) PROXY_STATE="${red}服务器断网${plain}" ;;
    *) PROXY_STATE="${red}异常，自动重连中${plain}" ;;
  esac
}

init_warp_instances_db() {
  mkdir -p "$SBFOLDER"
  if [ ! -f "$WARP_INST_FILE" ]; then
    touch "$WARP_INST_FILE"
    if [ -f "$SBFOLDER/warp-plus.log" ]; then
      local log_cmd=$(head -n 1 "$SBFOLDER/warp-plus.log" 2>/dev/null)
      local old_port=$(echo "$log_cmd" | grep -oP ':\K[0-9]+' | head -n 1)
      old_port=${old_port:-40000}
      local old_type="warp"
      local old_country="NONE"
      if echo "$log_cmd" | grep -q "usque"; then
        old_type="usque"
      elif echo "$log_cmd" | grep -q "warp-cli"; then
        old_type="warp-cli"
      elif echo "$log_cmd" | grep -q "--cfon"; then
        old_type="psiphon"
        old_country=$(echo "$log_cmd" | grep -oP '--country\s+\K[A-Z]+' | head -n 1)
        old_country=${old_country:-US}
      fi
      local old_tag="socks-out"
      echo "${old_port}|${old_type}|${old_country}|${old_tag}|running" > "$WARP_INST_FILE"
    fi
  fi
  if [ ! -f "$DNS_SNI_INST_FILE" ]; then
    touch "$DNS_SNI_INST_FILE"
  fi
  if [ ! -f "$SS_INST_FILE" ]; then
    touch "$SS_INST_FILE"
  fi
  if [ ! -f "$WG_INST_FILE" ]; then
    touch "$WG_INST_FILE"
  fi
  if [ ! -f "$SOCKS5_INST_FILE" ]; then
    touch "$SOCKS5_INST_FILE"
  fi
}

rebuild_singbox_outbounds() {
  init_warp_instances_db
  local clean_json=$(strip_json_comments "$SBFOLDER/sb.json" 2>/dev/null)
  
  [ -z "$clean_json" ] && return
  
  # 1. 重载 Socks5 & Shadowsocks Outbounds & WireGuard Endpoints
  local base_outs=$(echo "$clean_json" | jq '[.outbounds[] | del(.domain_strategy) | select(.type != "socks" and (.tag | startswith("ss-out-") | not) and (.tag | startswith("wg-out-") | not) and (.tag | startswith("socks5-out-") | not))]' 2>/dev/null)
  local base_eps=$(echo "$clean_json" | jq '[.endpoints[]? | select((.tag | startswith("wg-out-")) | not)]' 2>/dev/null)
  local socks_outs="[]"
  
  if [ -s "$WARP_INST_FILE" ]; then
    while IFS='|' read -r i_port i_type i_country i_tag i_status; do
      [[ -z "$i_port" || "$i_status" != "running" ]] && continue
      local item=$(jq -n \
        --arg tag "$i_tag" \
        --argjson port "$i_port" \
        '{type: "socks", tag: $tag, server: "127.0.0.1", server_port: $port, version: "5"}')
      socks_outs=$(echo "$socks_outs" | jq --argjson item "$item" '. + [$item]')
    done < "$WARP_INST_FILE"
  fi
  
  if ! echo "$socks_outs" | jq -e '.[] | select(.tag == "socks-out")' >/dev/null 2>&1; then
    local def_socks_port=$(echo "$socks_outs" | jq -r '.[0].server_port // 40000' 2>/dev/null)
    def_socks_port=${def_socks_port:-40000}
    [[ "$def_socks_port" == "null" ]] && def_socks_port=40000
    local socks_out_item=$(jq -n \
      --argjson port "$def_socks_port" \
      '{type: "socks", tag: "socks-out", server: "127.0.0.1", server_port: $port, version: "5"}')
    socks_outs=$(echo "$socks_outs" | jq --argjson item "$socks_out_item" '. + [$item]')
  fi

  local socks5_outs="[]"
  if [ -s "$SOCKS5_INST_FILE" ]; then
    while IFS='|' read -r s_server s_port s_user s_pass s_tag s_status; do
      [[ -z "$s_server" || "$s_status" != "running" ]] && continue
      local socks5_item=$(jq -n \
        --arg tag "$s_tag" \
        --arg server "$s_server" \
        --argjson port "$s_port" \
        '{type: "socks", tag: $tag, server: $server, server_port: $port, version: "5"}')
      if [[ -n "$s_user" || -n "$s_pass" ]]; then
        socks5_item=$(echo "$socks5_item" | jq --arg user "$s_user" --arg pass "$s_pass" '. + {username: $user, password: $pass}')
      fi
      socks5_outs=$(echo "$socks5_outs" | jq --argjson item "$socks5_item" '. + [$item]')
    done < "$SOCKS5_INST_FILE"
  fi

  local ss_outs="[]"
  if [ -s "$SS_INST_FILE" ]; then
    while IFS='|' read -r s_server s_port s_method s_password s_tag s_status; do
      [[ -z "$s_server" || "$s_status" != "running" ]] && continue
      local ss_item=$(jq -n \
        --arg tag "$s_tag" \
        --arg server "$s_server" \
        --argjson port "$s_port" \
        --arg method "$s_method" \
        --arg password "$s_password" \
        '{type: "shadowsocks", tag: $tag, server: $server, server_port: $port, method: $method, password: $password}')
      ss_outs=$(echo "$ss_outs" | jq --argjson item "$ss_item" '. + [$item]')
    done < "$SS_INST_FILE"
  fi

  local wg_eps="[]"
  if [ -s "$WG_INST_FILE" ]; then
    while IFS='|' read -r w_endpoint w_pvk w_addrs w_pbk w_psk w_res w_tag w_status; do
      [[ -z "$w_endpoint" || "$w_status" != "running" ]] && continue
      local addrs_json=$(echo "$w_addrs" | tr ',' '\n' | grep -v '^$' | jq -R . | jq -s .)
      local host="${w_endpoint%:*}"
      local port="${w_endpoint##*:}"
      port=${port:-51820}

      local wg_item=$(jq -n \
        --arg tag "$w_tag" \
        --arg server "$host" \
        --argjson port "$port" \
        --argjson addrs "$addrs_json" \
        --arg pvk "$w_pvk" \
        --arg pbk "$w_pbk" \
        '{type: "wireguard", tag: $tag, address: $addrs, private_key: $pvk, peers: [{address: $server, port: $port, public_key: $pbk, allowed_ips: ["0.0.0.0/0", "::/0"]}]}')

      if [ -n "$w_psk" ]; then
        wg_item=$(echo "$wg_item" | jq --arg psk "$w_psk" '.peers[0] += {pre_shared_key: $psk}')
      fi
      if [ -n "$w_res" ]; then
        # 支持 "1,2,3"、"[1, 2, 3]" 与 Base64 三种写法；sing-box 要求 reserved 写在 peers 内，且必须是 3 个 0-255 的数字
        local res_str=$(echo "$w_res" | tr -d '[] \t"')
        [[ "$res_str" =~ ^[A-Za-z0-9+/]{4}$ ]] && res_str=$(echo "$res_str" | base64 -d 2>/dev/null | od -An -tu1 | xargs | tr ' ' ',')
        local res_json=$(jq -cn --arg r "$res_str" '$r | split(",") | map(tonumber) | select(length == 3 and all(.[]; . >= 0 and . <= 255 and . == floor))' 2>/dev/null)
        if [ -n "$res_json" ]; then
          wg_item=$(echo "$wg_item" | jq --argjson res "$res_json" '.peers[0] += {reserved: $res}')
        else
          yellow "提示：[$w_tag] 的 Reserved 值 ($w_res) 格式无效，已忽略。"
        fi
      fi
      wg_eps=$(echo "$wg_eps" | jq --argjson item "$wg_item" '. + [$item]')
    done < "$WG_INST_FILE"
  fi
  
  local tmp_json=$(echo "$clean_json" | jq --argjson s "$socks_outs" --argjson s5 "$socks5_outs" --argjson ss "$ss_outs" --argjson wge "$wg_eps" --argjson b "$base_outs" --argjson e "$base_eps" '.outbounds = ($b + $s + $s5 + $ss) | .endpoints = ($e + $wge)')

  if ! echo "$tmp_json" | jq -e '(.outbounds[]? | select(.tag == "warp-out")), (.endpoints[]? | select(.tag == "warp-out"))' >/dev/null 2>&1; then
    local warp_out_item='{"type":"direct","tag":"warp-out"}'
    tmp_json=$(echo "$tmp_json" | jq --argjson item "$warp_out_item" '.outbounds += [$item]')
  fi

  # 2. 重载 DNS 代理与 SNI 反向代理规则
  if [ -f "$DNS_SNI_INST_FILE" ]; then
    local base_dns_servers=$(echo "$tmp_json" | jq '[.dns.servers[]? | select((.tag | startswith("dns-") | not) and (.tag | startswith("sni-") | not))]' 2>/dev/null)
    local base_dns_rules=$(echo "$tmp_json" | jq '[.dns.rules[]? | select(.action != "predefined" and ((.server // "") | (startswith("dns-") or startswith("sni-")) | not))]' 2>/dev/null)
    local base_route_rule_sets=$(echo "$tmp_json" | jq '.route.rule_set // []' 2>/dev/null)

    local add_dns_servers="[]"
    local add_dns_rules="[]"
    local add_route_rule_sets="[]"

    while IFS='|' read -r r_mode r_port r_target r_domains r_tag r_status r_rule_type r_geosites; do
      [[ -z "$r_mode" || "$r_status" != "running" ]] && continue
      
      # DNS 代理：转发到指定 DNS 服务器；SNI 反代：直接应答反代 IP
      # (hosts 类型 DNS 服务器只支持精确域名，无法覆盖子域名与规则集，故使用 predefined 应答)
      local dns_action
      if [[ "$r_mode" == "sni" ]]; then
        local rr_type="A"
        [[ "$r_target" == *:* ]] && rr_type="AAAA"
        dns_action=$(jq -n --arg rr "*. IN $rr_type $r_target" '{action: "predefined", answer: [$rr]}')
      else
        dns_action=$(jq -n --arg server "$r_tag" '{server: $server}')
      fi

      local dom_arr=$(echo "$r_domains" | tr ',' '\n' | grep -v '^$' | jq -R . | jq -s .)

      # 1. 处理后缀域名规则 (domain_suffix)
      if [[ $(echo "$dom_arr" | jq 'length' 2>/dev/null || echo 0) -gt 0 ]]; then
        local dom_d_rule=$(jq -n --argjson act "$dns_action" --argjson dom "$dom_arr" '{domain_suffix: $dom} + $act')
        add_dns_rules=$(echo "$add_dns_rules" | jq --argjson item "$dom_d_rule" '. + [$item]')
      fi

      # 2. 处理 规则集/rule-set 规则 (rule_set)
      if [[ -n "$r_geosites" ]]; then
        local rs_names="[]"
        while read -r raw_gname; do
          [[ -z "$raw_gname" ]] && continue
          local gname="$raw_gname"
          [[ "$gname" != geosite-* ]] && gname="geosite-${raw_gname}"
          rs_names=$(echo "$rs_names" | jq --arg g "$gname" '. + [$g]')

          local raw_short=${gname#geosite-}
          local srs_url="https://cdn.jsdelivr.net/gh/MetaCubeX/meta-rules-dat@sing/geo/geosite/${raw_short}.srs"
          local rs_item=$(jq -n --arg tag "$gname" --arg url "$srs_url" \
            '{tag: $tag, type: "remote", format: "binary", url: $url, download_detour: "direct"}')
          add_route_rule_sets=$(echo "$add_route_rule_sets" | jq --argjson item "$rs_item" \
            'if any(.[]; .tag == $item.tag) then . else . + [$item] end')
        done < <(echo "$r_geosites" | tr ',' '\n' | tr ' ' '\n')

        local geo_d_rule=$(jq -n --argjson act "$dns_action" --argjson rs "$rs_names" '{rule_set: $rs} + $act')
        add_dns_rules=$(echo "$add_dns_rules" | jq --argjson item "$geo_d_rule" '. + [$item]')
      fi

      # 3. 构造 DNS Server 条目
      if [[ "$r_mode" == "dns" ]]; then
        # 目标格式为 IP:端口，IPv6 地址本身含冒号，只能去掉最后一段；端口以单独保存的 r_port 为准
        local dns_ip=$(echo "${r_target%:*}" | tr -d '[]')
        local dns_p=${r_port:-53}

        local d_serv=$(jq -n --arg tag "$r_tag" --arg server "$dns_ip" --argjson port "$dns_p" \
          '{tag: $tag, type: "udp", server: $server, server_port: $port}')
        add_dns_servers=$(echo "$add_dns_servers" | jq --argjson item "$d_serv" '. + [$item]')
      fi
    done < "$DNS_SNI_INST_FILE"

    tmp_json=$(echo "$tmp_json" | jq --argjson serv "$base_dns_servers" --argjson add_serv "$add_dns_servers" \
      --argjson rule "$base_dns_rules" --argjson add_rule "$add_dns_rules" \
      --argjson base_rs "$base_route_rule_sets" --argjson add_rs "$add_route_rule_sets" \
      '.dns.servers = ($serv + $add_serv) | .dns.rules = ($add_rule + $rule) | .route.rule_set = ($base_rs + $add_rs | unique_by(.tag))')
  fi

  echo "$tmp_json" > /tmp/sb.json && mv /tmp/sb.json "$SBFOLDER/sb.json"
  prune_orphaned_rule_sets
}

# --- Helper: Prune Orphaned Rule Sets / Invalid Rules & Normalize Rule Order ---
# 规则顺序固定为：sniff -> 全局 resolve -> WARP 通道 resolve -> 分流出站规则 -> 兜底 direct。
# sing-box 中后执行的 resolve 会覆盖先执行的结果，因此通道 resolve 必须排在全局 resolve 之后。
# VPS 本地 IPv4/IPv6 通道的 resolve 由出站规则自动生成，并以 "network": ["tcp","udp"] 作标记，
# 以便与 WARP 通道的 resolve 区分。
prune_orphaned_rule_sets() {
  [ ! -f "$SBFOLDER/sb.json" ] && return
  jq '
    def match_keys: ["domain_suffix", "rule_set", "geosite", "geoip", "ip_cidr", "domain"];
    def declared: . as $r | any(match_keys[]; . as $k | $r | has($k));
    def filled: . as $r | any(match_keys[]; . as $k | $r[$k] != null and ($r[$k] | length) > 0);
    def is_sniff: .action == "sniff" and (keys - ["action", "sniffer", "timeout"]) == [];
    def is_global_resolve: .action == "resolve" and (keys - ["action", "strategy", "server", "disable_cache", "rewrite_ttl", "client_subnet"]) == [];
    def is_vps_resolve: .action == "resolve" and .network == ["tcp", "udp"];
    def is_channel_resolve: .action == "resolve" and declared and (is_vps_resolve | not);
    def is_catch_all: .outbound == "direct" and (keys - ["action", "outbound", "network"]) == [];
    def with_vps_resolve:
      ({"vps-outbound-v4": "prefer_ipv4", "vps-outbound-v6": "prefer_ipv6"}[.outbound // ""]) as $strat
      | if $strat != null then
          (del(.outbound) | .action = "resolve" | .strategy = $strat | .network = ["tcp", "udp"]), .
        else . end;

    reduce ("vps-outbound-v4", "vps-outbound-v6") as $t (.;
      if any(.outbounds[]?; .tag == $t) then . else .outbounds += [{"type": "direct", "tag": $t}] end)
    # 存在多个 DNS 服务器 (如添加了 DNS 代理通道) 时，sing-box 要求显式指定默认解析器，否则无法启动
    | ([.dns.servers[]?.tag | select(. != null and (startswith("dns-") or startswith("sni-") | not))][0]) as $resolver
    | (if .route.default_domain_resolver == null and $resolver != null then .route.default_domain_resolver = $resolver else . end)
    | ([.outbounds[]?.tag] + [.endpoints[]?.tag] | map(select(. != null)) | unique) as $valid_outs
    | [.route.rules[]?
        | select(is_vps_resolve | not)
        | select(.outbound == null or (.outbound as $ob | $valid_outs | index($ob) != null))
        | select(if declared then filled else (keys - ["action", "outbound"]) != [] or .outbound == null end)
      ] as $rules
    | .route.rules = (
        ([$rules[] | select(is_sniff)] | if length == 0 then [{"action": "sniff"}] else . end)
        + ([$rules[] | select(is_global_resolve)] | if length == 0 then [{"action": "resolve"}] else . end)
        + [$rules[] | select(is_channel_resolve)]
        + [$rules[] | select((is_sniff or is_global_resolve or is_channel_resolve or is_catch_all) | not) | with_vps_resolve]
        + [$rules[] | select(is_catch_all)]
      )
    | ([(.route.rules[]?, .dns.rules[]?)
         | ((.rule_set // empty) | if type == "array" then .[] else . end),
           ((.geosite // empty) | if type == "array" then .[] else . end | if startswith("geosite-") then . else "geosite-" + . end)
       ] | unique) as $active_rs
    | .route.rule_set = [(.route.rule_set // [])[] | select(.tag as $t | $active_rs | index($t) != null)]
  ' "$SBFOLDER/sb.json" > /tmp/sb.json 2>/dev/null && mv /tmp/sb.json "$SBFOLDER/sb.json"
}

# --- Domain Splitting & Routing Rules Compiler ---
# 用法: update_routing_rule <w4|w6|ad4|ad6|出站tag> <domain_suffix|geosite> "<以空格分隔的条目，留空表示清空>"
update_routing_rule() {
  local route_channel="$1"
  local rule_type="$2"
  local raw_items="$3"

  local target_outbound="" warp_strategy=""
  case "$route_channel" in
    w4) target_outbound="warp-out"; warp_strategy="prefer_ipv4" ;;
    w6) target_outbound="warp-out"; warp_strategy="prefer_ipv6" ;;
    ad4) target_outbound="vps-outbound-v4" ;;
    ad6) target_outbound="vps-outbound-v6" ;;
    *) target_outbound="$route_channel" ;;
  esac

  local match_key="domain_suffix"
  [[ "$rule_type" == "geosite" ]] && match_key="rule_set"

  local items
  items=$(jq -cn --arg raw "$raw_items" --arg key "$match_key" '
    $raw | split(" ") | map(select(. != "" and . != "0" and . != "DuolaD"))
    | if $key == "rule_set" then map("geosite-" + (sub("^geosite-"; "") | sub("\\.srs$"; ""))) else . end')

  jq --argjson items "$items" --arg key "$match_key" --arg ob "$target_outbound" --arg strat "$warp_strategy" '
    def has_key: .[$key] != null or ($key == "rule_set" and .geosite != null);
    def is_warp_resolve: .action == "resolve" and .network == null and (.strategy == "prefer_ipv4" or .strategy == "prefer_ipv6");
    def drop_key:
      del(.[$key]) | (if $key == "rule_set" then del(.geosite) else . end)
      | if .domain_suffix == null and .rule_set == null and .geosite == null and .domain == null then empty else . end;
    # 覆盖命中 sel 的规则；没有则追加 $new；$vals 为空则清除
    def set_items(sel; $vals; $new):
      if ($vals | length) == 0 then map(if sel and has_key then drop_key else . end)
      elif any(.[]; sel and has_key) then map(if sel and has_key then .[$key] = $vals else . end)
      else . + [$new + {($key): $vals}] end;

    (if $key == "rule_set" then
       .route.rule_set = (((.route.rule_set // []) + ($items | map({
         "tag": .,
         "type": "remote",
         "format": "binary",
         "url": ("https://cdn.jsdelivr.net/gh/MetaCubeX/meta-rules-dat@sing/geo/geosite/" + sub("^geosite-"; "") + ".srs"),
         "download_detour": "direct"
       }))) | unique_by(.tag))
     else . end)
    | .route.rules = ((.route.rules // [])
        | if $strat != "" then
            set_items(is_warp_resolve and .strategy == $strat; $items; {"action": "resolve", "strategy": $strat})
            | ([.[] | select(is_warp_resolve) | (.[$key] // [])[]] | unique) as $merged
            | set_items(.outbound == $ob; $merged; {"outbound": $ob})
          else
            set_items(.outbound == $ob; $items; {"outbound": $ob})
          end)
  ' "$SBFOLDER/sb.json" > /tmp/sb.json && mv /tmp/sb.json "$SBFOLDER/sb.json"
  prune_orphaned_rule_sets
}

sbymfl() {
  v4v6
  if [[ -z $v4 ]]; then
    vps_ipv4='无本地IPV4，自动回退IPV6'      
    vps_ipv6="当前IP：$v6"
  elif [[ -n $v4 && -n $v6 ]]; then
    vps_ipv4="当前IP：$v4"    
    vps_ipv6="当前IP：$v6"
  else
    vps_ipv4="当前IP：$v4"    
    vps_ipv6='无本地IPV6，自动回退IPV4'
  fi
  unset swg4 swd4 swd6 swg6 sad4 sag4 sad6 sag6
  
  local clean_json=$(strip_json_comments "$SBFOLDER/sb.json")
  extract_dom_jq='[ (.domain_suffix // [])[]? | select(. != "DuolaD") ]'
  extract_geo_jq='[ (.geosite // [])[]?, ((.rule_set // [])[]? | select(type=="string" and startswith("geosite-")) | sub("^geosite-";"")) ] | map(select(. != "DuolaD"))'
  
  wd4=$(echo "$clean_json" | jq -r "[ (.dns.rules[]? | select(.strategy == \"prefer_ipv4\")), (.route.rules[]? | select(.strategy == \"prefer_ipv4\" and .network == null)) | $extract_dom_jq ] | flatten | unique | join(\" \")" 2>/dev/null)
  args_wg4=$(echo "$clean_json" | jq -r "[ (.dns.rules[]? | select(.strategy == \"prefer_ipv4\")), (.route.rules[]? | select(.strategy == \"prefer_ipv4\" and .network == null)) | $extract_geo_jq ] | flatten | unique | join(\" \")" 2>/dev/null)
  
  wd6=$(echo "$clean_json" | jq -r "[ (.dns.rules[]? | select(.strategy == \"prefer_ipv6\")), (.route.rules[]? | select(.strategy == \"prefer_ipv6\" and .network == null)) | $extract_dom_jq ] | flatten | unique | join(\" \")" 2>/dev/null)
  args_wg6=$(echo "$clean_json" | jq -r "[ (.dns.rules[]? | select(.strategy == \"prefer_ipv6\")), (.route.rules[]? | select(.strategy == \"prefer_ipv6\" and .network == null)) | $extract_geo_jq ] | flatten | unique | join(\" \")" 2>/dev/null)
  
  ad4=$(echo "$clean_json" | jq -r "[ .route.rules[] | select(.outbound == \"vps-outbound-v4\") | $extract_dom_jq ] | flatten | unique | join(\" \")" 2>/dev/null)
  ag4=$(echo "$clean_json" | jq -r "[ .route.rules[] | select(.outbound == \"vps-outbound-v4\") | $extract_geo_jq ] | flatten | unique | join(\" \")" 2>/dev/null)
  
  ad6=$(echo "$clean_json" | jq -r "[ .route.rules[] | select(.outbound == \"vps-outbound-v6\") | $extract_dom_jq ] | flatten | unique | join(\" \")" 2>/dev/null)
  ag6=$(echo "$clean_json" | jq -r "[ .route.rules[] | select(.outbound == \"vps-outbound-v6\") | $extract_geo_jq ] | flatten | unique | join(\" \")" 2>/dev/null)

  if [[ -z "$wd4" && -z "$args_wg4" ]]; then
    wfl4="${yellow}【warp出站IPV4可用】未分流${plain}"
  else
    swd4=""; swg4=""
    [[ -n "$wd4" ]] && swd4="$wd4 "
    [[ -n "$args_wg4" ]] && swg4=$args_wg4
    wfl4="${yellow}【warp出站IPV4可用】已分流：$swd4$swg4${plain} "
  fi
  
  if [[ -z "$wd6" && -z "$args_wg6" ]]; then
    wfl6="${yellow}【warp出站IPV6自测】未分流${plain}"
  else
    swd6=""; swg6=""
    [[ -n "$wd6" ]] && swd6="$wd6 "
    [[ -n "$args_wg6" ]] && swg6=$args_wg6
    wfl6="${yellow}【warp出站IPV6自测】已分流：$swd6$swg6${plain} "
  fi
  
  if [[ -z "$ad4" && -z "$ag4" ]]; then
    adfl4="${yellow}【$vps_ipv4】未分流${plain}" 
  else
    sad4=""; sag4=""
    [[ -n "$ad4" ]] && sad4="$ad4 "
    [[ -n "$ag4" ]] && sag4=$ag4
    adfl4="${yellow}【$vps_ipv4】已分流：$sad4$sag4${plain} "
  fi
  
  if [[ -z "$ad6" && -z "$ag6" ]]; then
    adfl6="${yellow}【$vps_ipv6】未分流${plain}" 
  else
    sad6=""; sag6=""
    [[ -n "$ad6" ]] && sad6="$ad6 "
    [[ -n "$ag6" ]] && sag6=$ag6
    adfl6="${yellow}【$vps_ipv6】已分流：$sad6$sag6${plain} "
  fi
}

changefl() {
  sbactive
  blue "对所有协议进行统一的域名分流"
  blue "为确保分流可用，双栈IP（IPV4/IPV6）分流模式为优先模式"
  blue "warp-wireguard默认开启 (选项1与2)"
  blue "VPS本地出站分流 (选项3与4)"
  blue "动态代理与高级分流通道 (选项5及以上)"
  echo
  blue "当前Sing-box内核支持后缀域名与规则集/rule-set分流方式"
  echo
  yellow "注意："
  yellow "一、后缀域名方式只能填域名 (例：谷歌网站填写：google.com googleapis.com)"
  yellow "二、规则集/rule-set方式须填写规则集/rule-set规则名 (例：奈飞填写netflix ；迪士尼填写disney ；ChatGPT填写openai ；全局且绕过中国填写geolocation-!cn)"
  yellow "三、同一个完整域名或者规则集/rule-set切勿重复分流"
  yellow "四、如代理分流通道无网络，所填分流为黑名单模式，即屏蔽该网站访问 (VPS本地通道会自动回退到可用的IP协议)"
  changef
}

changef() {
  sbymfl
  echo
  green "1：重置warp-wireguard-ipv4优先分流域名 $wfl4"
  green "2：重置warp-wireguard-ipv6优先分流域名 $wfl6"
  green "3：重置VPS本地ipv4优先分流域名 $adfl4"
  green "4：重置VPS本地ipv6优先分流域名 $adfl6"

  init_warp_instances_db
  local clean_json=$(sed 's|^\s*//.*||g; s|[ \t]\+//.*||g' "$SBFOLDER/sb.json" 2>/dev/null)
  local dyn_idx=5
  declare -A inst_tags
  declare -A inst_descs
  declare -A inst_kinds
  declare -A inst_line_nums
  
  local has_dyn=0
  if [[ -s "$WARP_INST_FILE" || -s "$DNS_SNI_INST_FILE" || -s "$SS_INST_FILE" || -s "$WG_INST_FILE" || -s "$SOCKS5_INST_FILE" ]]; then
    has_dyn=1
    echo -e "\n${blue}【已检测到的出栈通道】${plain}"
  fi

  if [ -s "$WARP_INST_FILE" ]; then
    while IFS='|' read -r i_port i_type i_country i_tag i_status; do
      [[ -z "$i_port" || "$i_status" != "running" ]] && continue
      local country_disp="$i_country"
      [[ "$country_disp" == "NONE" || -z "$country_disp" ]] && country_disp="local"
      local cur_domain=$(echo "$clean_json" | jq -r --arg ob "$i_tag" "[ .route.rules[] | select(.outbound == \$ob) | $extract_dom_jq ] | flatten | unique | join(\" \")" 2>/dev/null)
      local cur_geo=$(echo "$clean_json" | jq -r --arg ob "$i_tag" "[ .route.rules[] | select(.outbound == \$ob) | $extract_geo_jq ] | flatten | unique | join(\" \")" 2>/dev/null)
      local cur_rule=""
      [[ -n "$cur_domain" ]] && cur_rule="$cur_domain"
      if [[ -n "$cur_geo" ]]; then
        [[ -n "$cur_rule" ]] && cur_rule="$cur_rule $cur_geo" || cur_rule="$cur_geo"
      fi
      local fl_status=""
      if [[ -z "$cur_rule" ]]; then
        fl_status="${yellow}未分流${plain}"
      else
        fl_status="${yellow}已分流：$cur_rule${plain}"
      fi
      green "$dyn_idx：重置 [Socks5代理] 通道 [$i_tag] (端口:$i_port/国家:$country_disp/类型:$i_type) 分流 $fl_status"
      inst_tags[$dyn_idx]="$i_tag"
      inst_descs[$dyn_idx]="$i_tag(端口:$i_port)"
      inst_kinds[$dyn_idx]="socks"
      ((dyn_idx++))
    done < "$WARP_INST_FILE"
  fi

  if [ -s "$SOCKS5_INST_FILE" ]; then
    while IFS='|' read -r s_server s_port s_user s_pass s_tag s_status; do
      [[ -z "$s_server" || "$s_status" != "running" ]] && continue
      local cur_domain=$(echo "$clean_json" | jq -r --arg ob "$s_tag" "[ .route.rules[]? | select(.outbound == \$ob) | $extract_dom_jq ] | flatten | unique | join(\" \")" 2>/dev/null)
      local cur_geo=$(echo "$clean_json" | jq -r --arg ob "$s_tag" "[ .route.rules[]? | select(.outbound == \$ob) | $extract_geo_jq ] | flatten | unique | join(\" \")" 2>/dev/null)
      local cur_rule=""
      [[ -n "$cur_domain" ]] && cur_rule="$cur_domain"
      if [[ -n "$cur_geo" ]]; then
        [[ -n "$cur_rule" ]] && cur_rule="$cur_rule $cur_geo" || cur_rule="$cur_geo"
      fi
      local fl_status=""
      if [[ -z "$cur_rule" ]]; then
        fl_status="${yellow}未分流${plain}"
      else
        fl_status="${yellow}已分流：$cur_rule${plain}"
      fi
      green "$dyn_idx：重置 [Socks5代理] 通道 [$s_tag] (目标:${s_server}:${s_port}) 分流 $fl_status"
      inst_tags[$dyn_idx]="$s_tag"
      inst_descs[$dyn_idx]="$s_tag(目标:${s_server}:${s_port})"
      inst_kinds[$dyn_idx]="socks5"
      ((dyn_idx++))
    done < "$SOCKS5_INST_FILE"
  fi

  if [ -s "$SS_INST_FILE" ]; then
    while IFS='|' read -r s_server s_port s_method s_password s_tag s_status; do
      [[ -z "$s_server" || "$s_status" != "running" ]] && continue
      local cur_domain=$(echo "$clean_json" | jq -r --arg ob "$s_tag" "[ .route.rules[] | select(.outbound == \$ob) | $extract_dom_jq ] | flatten | unique | join(\" \")" 2>/dev/null)
      local cur_geo=$(echo "$clean_json" | jq -r --arg ob "$s_tag" "[ .route.rules[] | select(.outbound == \$ob) | $extract_geo_jq ] | flatten | unique | join(\" \")" 2>/dev/null)
      local cur_rule=""
      [[ -n "$cur_domain" ]] && cur_rule="$cur_domain"
      if [[ -n "$cur_geo" ]]; then
        [[ -n "$cur_rule" ]] && cur_rule="$cur_rule $cur_geo" || cur_rule="$cur_geo"
      fi
      local fl_status=""
      if [[ -z "$cur_rule" ]]; then
        fl_status="${yellow}未分流${plain}"
      else
        fl_status="${yellow}已分流：$cur_rule${plain}"
      fi
      green "$dyn_idx：重置 [Shadowsocks代理] 通道 [$s_tag] (目标:${s_server}:${s_port}) 分流 $fl_status"
      inst_tags[$dyn_idx]="$s_tag"
      inst_descs[$dyn_idx]="$s_tag(目标:${s_server}:${s_port})"
      inst_kinds[$dyn_idx]="shadowsocks"
      ((dyn_idx++))
    done < "$SS_INST_FILE"
  fi

  if [ -s "$WG_INST_FILE" ]; then
    while IFS='|' read -r w_endpoint w_pvk w_addrs w_pbk w_psk w_res w_tag w_status; do
      [[ -z "$w_endpoint" || "$w_status" != "running" ]] && continue
      local cur_domain=$(echo "$clean_json" | jq -r --arg ob "$w_tag" "[ .route.rules[]? | select(.outbound == \$ob) | $extract_dom_jq ] | flatten | unique | join(\" \")" 2>/dev/null)
      local cur_geo=$(echo "$clean_json" | jq -r --arg ob "$w_tag" "[ .route.rules[]? | select(.outbound == \$ob) | $extract_geo_jq ] | flatten | unique | join(\" \")" 2>/dev/null)
      local cur_rule=""
      [[ -n "$cur_domain" ]] && cur_rule="$cur_domain"
      if [[ -n "$cur_geo" ]]; then
        [[ -n "$cur_rule" ]] && cur_rule="$cur_rule $cur_geo" || cur_rule="$cur_geo"
      fi
      local fl_status=""
      if [[ -z "$cur_rule" ]]; then
        fl_status="${yellow}未分流${plain}"
      else
        fl_status="${yellow}已分流：$cur_rule${plain}"
      fi
      green "$dyn_idx：重置 [WireGuard] 通道 [$w_tag] (目标:$w_endpoint) 分流 $fl_status"
      inst_tags[$dyn_idx]="$w_tag"
      inst_descs[$dyn_idx]="$w_tag(目标:$w_endpoint)"
      inst_kinds[$dyn_idx]="wireguard"
      ((dyn_idx++))
    done < "$WG_INST_FILE"
  fi

  if [ -s "$DNS_SNI_INST_FILE" ]; then
    local dns_sni_line_cnt=1
    while IFS='|' read -r r_mode r_port r_target r_domains r_tag r_status r_rule_type r_geosites; do
      if [[ -z "$r_mode" || "$r_status" != "running" ]]; then
        ((dns_sni_line_cnt++))
        continue
      fi
      local dom_str=$(echo "$r_domains" | tr ',' ' ')
      local geo_str=$(echo "$r_geosites" | tr ',' ' ')
      local cur_rule=""
      [[ -n "$dom_str" ]] && cur_rule="$dom_str"
      [[ -n "$geo_str" ]] && { [[ -n "$cur_rule" ]] && cur_rule="$cur_rule $geo_str" || cur_rule="$geo_str"; }
      local fl_status=""
      if [[ -z "$cur_rule" ]]; then
        fl_status="${yellow}未分流${plain}"
      else
        fl_status="${yellow}已分流：$cur_rule${plain}"
      fi
      local kind_desc="DNS代理"
      [[ "$r_mode" == "sni" ]] && kind_desc="SNI反代"
      green "$dyn_idx：重置 [$kind_desc] 通道 [$r_tag] ($r_target) 分流 $fl_status"
      inst_tags[$dyn_idx]="$r_tag"
      inst_descs[$dyn_idx]="$kind_desc:$r_tag($r_target)"
      inst_kinds[$dyn_idx]="$r_mode"
      inst_line_nums[$dyn_idx]="$dns_sni_line_cnt"
      ((dyn_idx++))
      ((dns_sni_line_cnt++))
    done < "$DNS_SNI_INST_FILE"
  fi

  green "0: 返回上层"
  echo
  readp "请选择:" menu
  
  if [ "$menu" = "1" ]; then
    readp "1: 使用后缀域名方式\n2: 使用 规则集/rule-set 方式\n3: 返回上层\n请选择:" menu_type
    if [ "$menu_type" = "1" ]; then
      readp "每个域名之间留空格，回车跳过表示重置清空 WARP-WireGuard IPv4 的分流通道:" w4flym
      update_routing_rule "w4" "domain_suffix" "$w4flym"
      restartsb && changef
    elif [ "$menu_type" = "2" ]; then
      readp "每个域名之间留空格，回车跳过表示重置清空 WARP-WireGuard IPv4 的分流通道:" w4flym
      update_routing_rule "w4" "geosite" "$w4flym"
      restartsb && changef
    else
      changef
    fi
  elif [ "$menu" = "2" ]; then
    readp "1: 使用后缀域名方式\n2: 使用 规则集/rule-set 方式\n3: 返回上层\n请选择:" menu_type
    if [ "$menu_type" = "1" ]; then
      readp "每个域名之间留空格，回车跳过表示重置清空 WARP-WireGuard IPv6 的分流通道:" w6flym
      update_routing_rule "w6" "domain_suffix" "$w6flym"
      restartsb && changef
    elif [ "$menu_type" = "2" ]; then
      readp "每个域名之间留空格，回车跳过表示重置清空 WARP-WireGuard IPv6 的分流通道:" w6flym
      update_routing_rule "w6" "geosite" "$w6flym"
      restartsb && changef
    else
      changef
    fi
  elif [ "$menu" = "3" ]; then
    readp "1: 使用后缀域名方式\n2: 使用 规则集/rule-set 方式\n3: 返回上层\n请选择:" menu_type
    if [ "$menu_type" = "1" ]; then
      readp "每个域名之间留空格，回车跳过表示重置清空 VPS 本地 IPv4 的分流通道:" ad4flym
      update_routing_rule "ad4" "domain_suffix" "$ad4flym"
      restartsb && changef
    elif [ "$menu_type" = "2" ]; then
      readp "每个域名之间留空格，回车跳过表示重置清空 VPS 本地 IPv4 的分流通道:" ad4flym
      update_routing_rule "ad4" "geosite" "$ad4flym"
      restartsb && changef
    else
      changef
    fi
  elif [ "$menu" = "4" ]; then
    readp "1: 使用后缀域名方式\n2: 使用 规则集/rule-set 方式\n3: 返回上层\n请选择:" menu_type
    if [ "$menu_type" = "1" ]; then
      readp "每个域名之间留空格，回车跳过表示重置清空 VPS 本地 IPv6 的分流通道:" ad6flym
      update_routing_rule "ad6" "domain_suffix" "$ad6flym"
      restartsb && changef
    elif [ "$menu_type" = "2" ]; then
      readp "每个域名之间留空格，回车跳过表示重置清空 VPS 本地 IPv6 的分流通道:" ad6flym
      update_routing_rule "ad6" "geosite" "$ad6flym"
      restartsb && changef
    else
      changef
    fi
  elif [[ -n "${inst_tags[$menu]}" ]]; then
    local target_tag="${inst_tags[$menu]}"
    local target_desc="${inst_descs[$menu]}"
    local kind="${inst_kinds[$menu]}"

    if [[ "$kind" == "socks" || "$kind" == "shadowsocks" || "$kind" == "wireguard" || "$kind" == "socks5" ]]; then
      readp "1: 使用后缀域名方式\n2: 使用 规则集/rule-set 方式\n3: 返回上层\n请选择:" menu_type
      if [ "$menu_type" = "1" ]; then
        readp "每个域名之间留空格，回车跳过表示重置清空 [$target_desc] 的分流通道:" dyn_flym
        update_routing_rule "$target_tag" "domain_suffix" "$dyn_flym"
        restartsb && changef
      elif [ "$menu_type" = "2" ]; then
        readp "每个域名之间留空格，回车跳过表示重置清空 [$target_desc] 的分流通道:" dyn_flym
        update_routing_rule "$target_tag" "geosite" "$dyn_flym"
        restartsb && changef
      else
        changef
      fi
    else
      local line_num="${inst_line_nums[$menu]}"
      local target_line=$(sed -n "${line_num}p" "$DNS_SNI_INST_FILE")
      if [[ -n "$target_line" ]]; then
        local r_mode=$(echo "$target_line" | cut -d'|' -f1)
        local r_port=$(echo "$target_line" | cut -d'|' -f2)
        local r_target=$(echo "$target_line" | cut -d'|' -f3)
        local r_domains=$(echo "$target_line" | cut -d'|' -f4)
        local r_tag=$(echo "$target_line" | cut -d'|' -f5)
        local r_status=$(echo "$target_line" | cut -d'|' -f6)
        local r_rule_type=$(echo "$target_line" | cut -d'|' -f7)
        local r_geosites=$(echo "$target_line" | cut -d'|' -f8)

        local dom_str=$(echo "$r_domains" | tr ',' ' ')
        local geo_str=$(echo "$r_geosites" | tr ',' ' ')

        readp "1: 使用后缀域名方式\n2: 使用 规则集/rule-set 方式\n3: 返回上层\n请选择:" menu_type

        if [ "$menu_type" = "1" ]; then
          readp "每个域名之间留空格，回车跳过表示重置清空 [$target_desc] 的分流通道：" raw_doms
          local formatted_doms=$(echo "$raw_doms" | tr ',' ' ' | tr -s ' ' | tr ' ' ',' | sed 's/^,//; s/,$//')
          r_domains="$formatted_doms"
        elif [ "$menu_type" = "2" ]; then
          readp "每个域名之间留空格，回车跳过表示重置清空 [$target_desc] 的分流通道：" raw_geos
          local formatted_geos=$(echo "$raw_geos" | tr ',' ' ' | tr -s ' ' | tr ' ' ',' | sed 's/^,//; s/,$//')
          r_geosites="$formatted_geos"
        else
          changef
          return
        fi

        local new_line="${r_mode}|${r_port}|${r_target}|${r_domains}|${r_tag}|${r_status}|${r_rule_type}|${r_geosites}"
        sed -i "${line_num}c\\${new_line}" "$DNS_SNI_INST_FILE"
        rebuild_singbox_outbounds
        restartsb
        green "[$target_desc] 域名分流规则更新成功！"
        sleep 2
        changef
      fi
    fi
  else
    sb
  fi
}

restartsb() {
  sync_configs_from_sb_json
  if command -v apk >/dev/null 2>&1; then
    rc-service sing-box restart
  else
    systemctl enable sing-box >/dev/null 2>&1
    systemctl start sing-box >/dev/null 2>&1
    systemctl restart sing-box >/dev/null 2>&1
  fi
  caddy_ok=true
  # 配置检查未通过时不重启，让正在运行的 Caddy 继续工作
  if [[ -f /usr/local/bin/caddy ]] && write_caddyfile; then
    if caddy_running; then
      restart_caddy
    elif has_caddy_proto; then
      caddy_ok=false
    fi
  fi
  # VMess-WS 的端口变更或协议被删除时，临时隧道需要同步更新
  sync_argo_temp
  # 内置 WARP 出口的分流规则变更后，健康检查需要同步启用或移除
  sync_health_service
}

stclre() {
  if [ ! -f "$SBFOLDER/sb.json" ]; then
    red "未正常安装 Sing-box" && sleep 2 && sb
    return
  fi
  echo
  green "关闭/重启 Sing-box："
  echo
  green "1: 重启 Sing-box"
  green "2: 关闭 Sing-box"
  green "0: 返回主菜单"
  echo
  readp "请选择【0-2】:" menu
  case "$menu" in
    1 )
      # “关闭 Sing-box”会同时停止 Caddy，重启时一起恢复
      local caddy_stopped=false
      [[ -f /usr/local/bin/caddy ]] && ! caddy_running && has_caddy_proto && caddy_stopped=true
      restartsb
      $caddy_stopped && restart_caddy
      green "Sing-box 服务已重启\n"
      $caddy_ok || yellow "Caddy 没有正常运行，请先处理上面的错误\n"
      sleep 2 && sb
      ;;
    2 )
      if command -v apk >/dev/null 2>&1; then
        rc-service sing-box stop
        rc-service caddy stop 2>/dev/null
      else
        systemctl stop sing-box
        systemctl disable sing-box >/dev/null 2>&1
        systemctl stop caddy 2>/dev/null
      fi
      green "Sing-box 服务已关闭\n" && sleep 2 && sb
      ;;
    0 )
      sb
      ;;
    * )
      stclre
      ;;
  esac
}


# --- Local WARP plus Socks5 Proxy Manager (Multi-Instance) ---
inswarpplus() {
  sbactive
  init_warp_instances_db

  # 除了正在监听的端口，已有实例登记的端口也视为占用：实例暂时停止时端口会空出来，不能再分配
  port_in_use() {
    ss -tnl 2>/dev/null | awk '{print $4}' | grep -q ":$1\$" && return 0
    grep -qs "^$1|" "$WARP_INST_FILE" && return 0
    cat "$SBFOLDER"/warp_inst_*/ports.conf 2>/dev/null | grep -qw "$1"
  }

  find_free_port() {
    local start_port=${1:-40000}
    local port=$start_port
    while true; do
      if ! port_in_use "$port"; then
        echo "$port"
        return 0
      fi
      port=$((port+1))
    done
  }

  # 旧版脚本没有安装 unzip，已部署过的系统不会重跑依赖安装，因此使用前再确认一次
  ensure_unzip() {
    command -v unzip >/dev/null 2>&1 && return 0
    green "正在安装 unzip..."
    if command -v apk >/dev/null 2>&1; then
      apk add unzip
    elif command -v apt-get >/dev/null 2>&1; then
      apt-get -o DPkg::Lock::Timeout=120 install -y unzip || { apt-get update && apt-get -o DPkg::Lock::Timeout=120 install -y unzip; }
    elif command -v dnf >/dev/null 2>&1; then
      dnf install -y unzip
    else
      yum install -y unzip
    fi >/dev/null 2>&1
    command -v unzip >/dev/null 2>&1 && return 0
    red "unzip 安装失败，请手动安装后重试。"
    return 1
  }

  # 获取 GitHub 仓库的最新版本号 (不含开头的 v)，API 限流或网络异常时为空
  latest_release() {
    curl -sL --max-time 10 "https://api.github.com/repos/$1/releases/latest" | grep -oP '"tag_name":\s*"v?\K[^"]+'
  }

  # 依次尝试各下载地址，直到成功解压出指定程序；全部失败时返回 1，不留下残缺文件
  # 用法: fetch_core <名称> <安装路径> <压缩包内文件名> <下载地址...>
  fetch_core() {
    local name="$1" dest="$2" member="$3" url tmp
    shift 3
    tmp=$(mktemp -d "$SBFOLDER/download.XXXXXX") || return 1
    for url in "$@"; do
      green "正在下载 $name：${url##*/}"
      if ! curl -fL -# --connect-timeout 15 --retry 2 -o "$tmp/archive" "$url"; then
        yellow "$name 下载失败：$url"
        continue
      fi
      if [[ "$url" == *.zip ]]; then
        unzip -oq "$tmp/archive" "$member" -d "$tmp" >/dev/null 2>&1
      else
        tar -zxf "$tmp/archive" -C "$tmp" "$member" >/dev/null 2>&1
      fi
      if [ $? -eq 0 ] && [ -s "$tmp/$member" ] && chmod 755 "$tmp/$member" && mv -f "$tmp/$member" "$dest"; then
        rm -rf "$tmp"
        return 0
      fi
      yellow "$name 解压或安装失败，文件可能不完整。"
    done
    rm -rf "$tmp"
    red "$name 安装失败，请检查网络与磁盘空间后重试。"
    return 1
  }

  core_arch() {
    case $(uname -m) in
      aarch64) echo arm64 ;;
      x86_64) echo amd64 ;;
      *) red "不支持的架构：$(uname -m)" >&2; return 1 ;;
    esac
  }

  ensure_usque() {
    [ -x /usr/local/bin/usque ] && return 0
    local cpu ver fallback=5.0.0 url="https://github.com/Diniboy1123/usque/releases/download"
    cpu=$(core_arch) && ensure_unzip || return 1
    ver=$(latest_release Diniboy1123/usque)
    ver=${ver:-$fallback}
    set -- "$url/v$ver/usque_${ver}_linux_$cpu.zip"
    [ "$ver" != "$fallback" ] && set -- "$@" "$url/v$fallback/usque_${fallback}_linux_$cpu.zip"
    fetch_core Usque /usr/local/bin/usque usque "$@"
  }

  register_usque() {
    [ -s "$1" ] && return 0
    local out
    green "正在注册 WARP 账户..."
    out=$(echo "y" | timeout 60 /usr/local/bin/usque register -c "$1" 2>&1)
    [ -s "$1" ] && return 0
    rm -f "$1"
    red "WARP 账户注册失败：$(tail -n 1 <<< "$out" | cut -c1-200)"
    return 1
  }

  # --- WARP-cli (Cloudflare 官方客户端) ---
  # 所有调用都带 --accept-tos 与超时，避免停在条款确认或因服务无响应而卡住
  warp_cli() { timeout 30 warp-cli --accept-tos "$@" 2>&1; }

  # 从 Cloudflare 官方源安装 cloudflare-mesh：与 cloudflare-warp 的守护进程和 warp-cli 相同，但不含图形界面依赖。
  # 两个包互相冲突，因此已有 warp-cli 时直接沿用，不更换软件包。
  ensure_warp_cli() {
    if ! command -v warp-cli >/dev/null 2>&1; then
      local os_id=$(. /etc/os-release 2>/dev/null; echo "$ID")
      local os_ver=$(. /etc/os-release 2>/dev/null; echo "$VERSION_ID")
      local os_code=$(. /etc/os-release 2>/dev/null; echo "$VERSION_CODENAME")

      case $(uname -m) in
        x86_64|aarch64) ;;
        *) red "WARP-cli 仅支持 amd64 / arm64 架构，请改用 Usque 方案。"; return 1 ;;
      esac
      if [ ! -d /run/systemd/system ]; then
        red "WARP-cli 需要 systemd，当前系统不支持，请改用 Usque 方案。"
        return 1
      fi

      case "$os_id:$os_ver" in
        debian:12|debian:13|ubuntu:22.04|ubuntu:24.04|ubuntu:26.04)
          green "正在从 Cloudflare 官方源安装 cloudflare-mesh (WARP-cli 无图形界面版)..."
          local keyring="/usr/share/keyrings/cloudflare-warp-archive-keyring.gpg"
          local apt_list="/etc/apt/sources.list.d/cloudflare-client.list"
          local apt_opts="-o DPkg::Lock::Timeout=120"
          export DEBIAN_FRONTEND=noninteractive
          if ! command -v gpg >/dev/null 2>&1; then
            apt-get $apt_opts update && apt-get $apt_opts install -y --no-install-recommends gnupg
          fi
          mark_warp_cli_files "$keyring" "$apt_list"
          if ! curl -fsSL --retry 2 --max-time 30 https://pkg.cloudflareclient.com/pubkey.gpg -o "$SBFOLDER/cf-pubkey.gpg" \
            || ! gpg --yes --dearmor --output "$keyring" "$SBFOLDER/cf-pubkey.gpg"; then
            rm -f "$SBFOLDER/cf-pubkey.gpg"
            remove_warp_cli_files
            red "获取 Cloudflare 软件源公钥失败！"
            return 1
          fi
          rm -f "$SBFOLDER/cf-pubkey.gpg"
          echo "deb [signed-by=$keyring] https://pkg.cloudflareclient.com/ $os_code main" > "$apt_list"
          chmod 644 "$keyring" "$apt_list"
          apt-get $apt_opts update
          apt-get $apt_opts install -y --no-install-recommends cloudflare-mesh
          ;;
        rhel:9|rhel:9.*|rhel:10|rhel:10.*|fedora:43|fedora:44)
          green "正在从 Cloudflare 官方源安装 cloudflare-mesh (WARP-cli 无图形界面版)..."
          if ! curl -fsSL --retry 2 --max-time 30 https://pkg.cloudflareclient.com/cloudflare-warp-ascii.repo -o "$SBFOLDER/cf-warp.repo"; then
            red "获取 Cloudflare 软件源配置失败！"
            return 1
          fi
          mark_warp_cli_files /etc/yum.repos.d/cloudflare-warp.repo
          install -m 0644 "$SBFOLDER/cf-warp.repo" /etc/yum.repos.d/cloudflare-warp.repo
          rm -f "$SBFOLDER/cf-warp.repo"
          dnf install -y cloudflare-mesh
          ;;
        *)
          red "Cloudflare 官方源不支持当前系统 (${os_id:-未知} ${os_ver})，请改用 Usque 方案。"
          return 1
          ;;
      esac

      if ! command -v warp-cli >/dev/null 2>&1; then
        remove_warp_cli_files
        red "cloudflare-mesh 安装失败，请查看上方错误信息。"
        return 1
      fi
    fi

    systemctl enable --now warp-svc >/dev/null 2>&1
    local i
    for ((i = 0; i < 30; i++)); do
      [ -S /run/cloudflare-warp/warp_service ] && return 0
      sleep 1
    done
    red "warp-svc 服务启动超时！最近日志："
    journalctl -u warp-svc -n 10 --no-pager 2>/dev/null
    return 1
  }

  # 必须确认已处于 proxy 模式才能连接：默认的 warp 模式会接管整机流量，可能导致 SSH 断线
  start_warp_cli_proxy() {
    local port="$1"
    local out i
    ensure_warp_cli || return 1

    if warp_cli status | grep -q "Connected"; then
      yellow "检测到 WARP-cli 已在连接中，继续将断开现有连接并改为 Socks5 代理模式。"
      local confirm_switch=""
      readp "是否继续？[y/N] (默认否):" confirm_switch
      [[ ! "$confirm_switch" =~ ^[Yy]$ ]] && red "已取消。" && return 1
      warp_cli disconnect >/dev/null
    fi

    if ! warp_cli registration show >/dev/null; then
      green "正在注册 WARP 账户..."
      for ((i = 1; i <= 5; i++)); do
        out=$(warp_cli registration new) && break
        sleep 3
      done
      if ! warp_cli registration show >/dev/null; then
        red "WARP 账户注册失败：$out"
        return 1
      fi
    fi

    if ! out=$(warp_cli mode proxy) || ! out=$(warp_cli proxy port "$port"); then
      red "WARP-cli 代理模式设置失败：$out"
      return 1
    fi
    if ! warp_cli settings | grep -q "WarpProxy on port $port"; then
      red "WARP-cli 未能切换到代理模式，为避免接管整机流量，未建立连接。"
      return 1
    fi

    if ! out=$(warp_cli connect); then
      red "WARP-cli 连接失败：$out"
      stop_warp_cli_proxy
      return 1
    fi
    for ((i = 0; i < 30; i++)); do
      out=$(warp_cli status)
      if grep -q "Connected" <<< "$out" && ss -tnlp 2>/dev/null | grep -w "127.0.0.1:$port" | grep -q "warp-svc"; then
        return 0
      fi
      sleep 1
    done
    red "WARP-cli 连接超时：$out"
    stop_warp_cli_proxy
    return 1
  }

  # 只断开连接，保留软件包与注册信息，便于再次添加
  stop_warp_cli_proxy() {
    command -v warp-cli >/dev/null 2>&1 && warp_cli disconnect >/dev/null
  }

  ensure_warp_plus() {
    [ -x "$SBFOLDER/warp-plus" ] && return 0
    local cpu ver fallback=2.2.2 url="https://github.com/voidr3aper-anon/Vwarp/releases/download"
    cpu=$(core_arch) && ensure_unzip || return 1
    ver=$(latest_release voidr3aper-anon/Vwarp)
    ver=${ver:-$fallback}
    set -- "$url/v$ver/vwarp_linux-$cpu.zip"
    [ "$ver" != "$fallback" ] && set -- "$@" "$url/v$fallback/vwarp_linux-$cpu.zip"
    fetch_core Vwarp "$SBFOLDER/warp-plus" vwarp "$@"
  }

  ensure_gost() {
    [ -x /usr/local/bin/gost ] && return 0
    local cpu ver fallback=3.3.3 url="https://github.com/go-gost/gost/releases/download"
    cpu=$(core_arch) || return 1
    ver=$(latest_release go-gost/gost)
    ver=${ver:-$fallback}
    set -- "$url/v$ver/gost_${ver}_linux_$cpu.tar.gz"
    [ "$ver" != "$fallback" ] && set -- "$@" "$url/v$fallback/gost_${fallback}_linux_$cpu.tar.gz"
    fetch_core Gost /usr/local/bin/gost gost "$@"
  }

b64_decode_ss() {
  local input="$1"
  input=$(echo "$input" | tr '_-' '/+')
  local mod=$((${#input} % 4))
  if [ $mod -eq 2 ]; then
    input="${input}=="
  elif [ $mod -eq 3 ]; then
    input="${input}="
  fi
  echo "$input" | base64 -d 2>/dev/null || echo "$input" | base64 --decode 2>/dev/null || openssl base64 -d -A <<< "$input" 2>/dev/null
}

parse_ss_link() {
  local uri="$1"
  uri=$(echo "$uri" | tr -d '\r\n' | sed 's/^[ \t]*//;s/[ \t]*$//')
  
  if [[ "$uri" != ss://* ]]; then
    return 1
  fi
  
  local main_part="${uri#ss://}"
  local tag=""
  
  if [[ "$main_part" == *"#"* ]]; then
    tag="${main_part#*#}"
    main_part="${main_part%%#*}"
  fi
  
  tag=$(printf '%b' "${tag//%/\\x}" 2>/dev/null || echo "$tag")
  main_part="${main_part%%\?*}"
  
  local method=""
  local password=""
  local host=""
  local port=""
  
  if [[ "$main_part" == *"@"* ]]; then
    local userinfo="${main_part%%@*}"
    local host_port="${main_part#*@}"
    
    if [[ "$userinfo" == *":"* ]]; then
      method="${userinfo%%:*}"
      password="${userinfo#*:}"
    else
      local decoded=$(b64_decode_ss "$userinfo")
      if [[ "$decoded" == *":"* ]]; then
        method="${decoded%%:*}"
        password="${decoded#*:}"
      fi
    fi
    
    if [[ "$host_port" == *":"* ]]; then
      host="${host_port%:*}"
      port="${host_port##*:}"
    fi
  else
    local decoded=$(b64_decode_ss "$main_part")
    if [[ "$decoded" == *"@"* ]]; then
      local userinfo="${decoded%%@*}"
      local host_port="${decoded#*@}"
      if [[ "$userinfo" == *":"* ]]; then
        method="${userinfo%%:*}"
        password="${userinfo#*:}"
      fi
      if [[ "$host_port" == *":"* ]]; then
        host="${host_port%:*}"
        port="${host_port##*:}"
      fi
    fi
  fi

  host=$(echo "$host" | sed 's/^\[//;s/\]$//')

  if [[ -n "$host" && -n "$port" && -n "$method" && -n "$password" ]]; then
    echo "${host}|${port}|${method}|${password}|${tag}"
    return 0
  else
    return 1
  fi
}

parse_wg_conf() {
  local conf_file="$1"
  if [ ! -f "$conf_file" ]; then
    return 1
  fi

  local pvk=""
  local addrs=""
  local pbk=""
  local psk=""
  local endpoint=""
  local reserved=""

  local section=""
  while IFS= read -r raw_line || [ -n "$raw_line" ]; do
    local line=$(echo "$raw_line" | tr -d '\r' | sed 's/^[ \t]*//;s/[ \t]*$//')
    [[ -z "$line" || "$line" == "#"* || "$line" == ";"* ]] && continue

    if [[ "$line" == "["*"]" ]]; then
      section=$(echo "$line" | tr '[:upper:]' '[:lower:]' | tr -d '[] \t')
      continue
    fi

    local key=$(echo "$line" | cut -d'=' -f1 | tr '[:upper:]' '[:lower:]' | tr -d ' \t')
    local val=$(echo "$line" | cut -d'=' -f2- | sed 's/^[ \t]*//;s/[ \t]*$//')

    if [ "$section" = "interface" ]; then
      case "$key" in
        privatekey) pvk="$val" ;;
        address) 
          if [ -z "$addrs" ]; then
            addrs="$val"
          else
            addrs="${addrs},${val}"
          fi
          ;;
      esac
    elif [ "$section" = "peer" ]; then
      case "$key" in
        publickey) pbk="$val" ;;
        presharedkey) psk="$val" ;;
        endpoint) endpoint="$val" ;;
        reserved) reserved="$val" ;;
      esac
    fi
  done < "$conf_file"

  addrs=$(echo "$addrs" | tr ',' '\n' | tr -d ' ' | grep -v '^$' | tr '\n' ',' | sed 's/,$//')

  if [[ -n "$pvk" && -n "$pbk" && -n "$endpoint" && -n "$addrs" ]]; then
    echo "${endpoint}|${pvk}|${addrs}|${pbk}|${psk}|${reserved}"
    return 0
  else
    return 1
  fi
}

parse_socks5_link() {
  local uri="$1"
  uri=$(echo "$uri" | tr -d '\r\n' | sed 's/^[ \t]*//;s/[ \t]*$//')

  local host=""
  local port=""
  local user=""
  local pass=""
  local tag=""

  if [[ "$uri" == tg://socks\?* || "$uri" == "https://t.me/socks?"* || "$uri" == "tg://proxy?"* ]]; then
    local query="&${uri#*\?}&"
    host=$(echo "$query" | sed -n 's/.*[&?]server=\([^&]*\).*/\1/p')
    port=$(echo "$query" | sed -n 's/.*[&?]port=\([^&]*\).*/\1/p')
    user=$(echo "$query" | sed -n 's/.*[&?]user=\([^&]*\).*/\1/p')
    pass=$(echo "$query" | sed -n 's/.*[&?]pass=\([^&]*\).*/\1/p')
    tag="tg-socks5"
  elif [[ "$uri" == socks5://* || "$uri" == socks://* ]]; then
    local main_part="${uri#*://}"
    if [[ "$main_part" == *"#"* ]]; then
      tag="${main_part#*#}"
      main_part="${main_part%%#*}"
    fi
    tag=$(printf '%b' "${tag//%/\\x}" 2>/dev/null || echo "$tag")
    main_part="${main_part%%\?*}"

    if [[ "$main_part" != *"@"* && "$main_part" != *":"* ]]; then
      local decoded=$(b64_decode_ss "$main_part")
      [[ -n "$decoded" ]] && main_part="$decoded"
    fi

    if [[ "$main_part" == *"@"* ]]; then
      local userinfo="${main_part%%@*}"
      local host_port="${main_part#*@}"

      if [[ "$userinfo" == *":"* ]]; then
        user="${userinfo%%:*}"
        pass="${userinfo#*:}"
      else
        local decoded_u=$(b64_decode_ss "$userinfo")
        if [[ "$decoded_u" == *":"* ]]; then
          user="${decoded_u%%:*}"
          pass="${decoded_u#*:}"
        else
          user="$userinfo"
        fi
      fi

      if [[ "$host_port" == *"["*"]"* ]]; then
        host="${host_port%\]*}"
        host="${host#*\[}"
        port="${host_port##*:}"
      elif [[ "$host_port" == *":"* ]]; then
        host="${host_port%:*}"
        port="${host_port##*:}"
      fi
    else
      if [[ "$main_part" == *"["*"]"* ]]; then
        host="${main_part%\]*}"
        host="${host#*\[}"
        port="${main_part##*:}"
      elif [[ "$main_part" == *":"* ]]; then
        host="${main_part%:*}"
        port="${main_part##*:}"
      else
        local decoded_all=$(b64_decode_ss "$main_part")
        if [[ "$decoded_all" == *"@"* ]]; then
          local u_info="${decoded_all%%@*}"
          local hp="${decoded_all#*@}"
          user="${u_info%%:*}"
          pass="${u_info#*:}"
          if [[ "$hp" == *"["*"]"* ]]; then
            host="${hp%\]*}"
            host="${host#*\[}"
          else
            host="${hp%:*}"
          fi
          port="${hp##*:}"
        elif [[ "$decoded_all" == *":"* ]]; then
          host="${decoded_all%:*}"
          port="${decoded_all##*:}"
        fi
      fi
    fi
  else
    return 1
  fi

  host=$(echo "$host" | sed 's/^\[//;s/\]$//')
  user=$(printf '%b' "${user//%/\\x}" 2>/dev/null || echo "$user")
  pass=$(printf '%b' "${pass//%/\\x}" 2>/dev/null || echo "$pass")

  if [[ -n "$host" && -n "$port" && "$port" =~ ^[0-9]+$ && "$port" -ge 1 && "$port" -le 65535 ]]; then
    echo "${host}|${port}|${user}|${pass}|${tag}"
    return 0
  else
    return 1
  fi
}

  list_warp_instances() {
    init_warp_instances_db
    
    local has_socks=0
    local has_socks5=0
    local has_ss=0
    local has_wg=0
    local has_dns_sni=0
    [[ -s "$WARP_INST_FILE" ]] && has_socks=1
    [[ -s "$SOCKS5_INST_FILE" ]] && has_socks5=1
    [[ -s "$SS_INST_FILE" ]] && has_ss=1
    [[ -s "$WG_INST_FILE" ]] && has_wg=1
    [[ -s "$DNS_SNI_INST_FILE" ]] && has_dns_sni=1

    echo -e "${blue}----------------------------------------------------------------------------------${plain}"
    if [[ $has_socks -eq 0 && $has_socks5 -eq 0 && $has_ss -eq 0 && $has_wg -eq 0 && $has_dns_sni -eq 0 ]]; then
      echo -e "${yellow} 暂无运行中的 出站代理实例 或分流规则。${plain}"
    else
      local count=1

      if [[ $has_socks -eq 1 ]]; then
        while IFS='|' read -r i_port i_type i_country i_tag i_status; do
          [[ -z "$i_port" ]] && continue
          local type_str="Socks5"
          [[ "$i_type" != "NONE" && -n "$i_type" ]] && type_str="Socks5($i_type)"
          local target_str="端口: $i_port"
          local tag_str="Tag: $i_tag"
          [[ ${#target_str} -gt 28 ]] && target_str="${target_str:0:25}..."
          [[ ${#tag_str} -gt 28 ]] && tag_str="${tag_str:0:25}..."
          get_proxy_state "$i_port" "$i_type"
          printf " ${green}[%-2d]${plain}  %-16s  %-28s  %-28s  %b\n" \
            "$count" "$type_str" "$target_str" "$tag_str" "$PROXY_STATE"
          ((count++))
        done < "$WARP_INST_FILE"
      fi

      if [[ $has_socks5 -eq 1 ]]; then
        while IFS='|' read -r s_server s_port s_user s_pass s_tag s_status; do
          [[ -z "$s_server" ]] && continue
          local type_str="Socks5"
          local target_str="目标: ${s_server}:${s_port}"
          local tag_str="Tag: $s_tag"
          [[ ${#target_str} -gt 28 ]] && target_str="${target_str:0:25}..."
          [[ ${#tag_str} -gt 28 ]] && tag_str="${tag_str:0:25}..."
          printf " ${green}[%-2d]${plain}  %-16s  %-28s  %-28s  ${green}%s${plain}\n" \
            "$count" "$type_str" "$target_str" "$tag_str" "已配置"
          ((count++))
        done < "$SOCKS5_INST_FILE"
      fi

      if [[ $has_ss -eq 1 ]]; then
        while IFS='|' read -r s_server s_port s_method s_password s_tag s_status; do
          [[ -z "$s_server" ]] && continue
          local type_str="Shadowsocks"
          local target_str="目标: ${s_server}:${s_port}"
          local tag_str="Tag: $s_tag"
          [[ ${#target_str} -gt 28 ]] && target_str="${target_str:0:25}..."
          [[ ${#tag_str} -gt 28 ]] && tag_str="${tag_str:0:25}..."
          printf " ${green}[%-2d]${plain}  %-16s  %-28s  %-28s  ${green}%s${plain}\n" \
            "$count" "$type_str" "$target_str" "$tag_str" "已配置"
          ((count++))
        done < "$SS_INST_FILE"
      fi

      if [[ $has_wg -eq 1 ]]; then
        while IFS='|' read -r w_endpoint w_pvk w_addrs w_pbk w_psk w_res w_tag w_status; do
          [[ -z "$w_endpoint" ]] && continue
          local type_str="WireGuard"
          local target_str="目标: ${w_endpoint}"
          local tag_str="Tag: $w_tag"
          [[ ${#target_str} -gt 28 ]] && target_str="${target_str:0:25}..."
          [[ ${#tag_str} -gt 28 ]] && tag_str="${tag_str:0:25}..."
          printf " ${green}[%-2d]${plain}  %-16s  %-28s  %-28s  ${green}%s${plain}\n" \
            "$count" "$type_str" "$target_str" "$tag_str" "已配置"
          ((count++))
        done < "$WG_INST_FILE"
      fi

      if [[ $has_dns_sni -eq 1 ]]; then
        while IFS='|' read -r r_mode r_port r_target r_domains r_tag r_status r_rule_type; do
          [[ -z "$r_mode" ]] && continue
          local display_type="DNS代理"
          [[ "$r_mode" == "sni" ]] && display_type="SNI反代"
          local target_str="目标: $r_target"
          local tag_str="Tag: $r_tag"
          [[ ${#target_str} -gt 28 ]] && target_str="${target_str:0:25}..."
          [[ ${#tag_str} -gt 28 ]] && tag_str="${tag_str:0:25}..."
          printf " ${green}[%-2d]${plain}  %-16s  %-28s  %-28s  ${green}%s${plain}\n" \
            "$count" "$display_type" "$target_str" "$tag_str" "已配置"
          ((count++))
        done < "$DNS_SNI_INST_FILE"
      fi
    fi
    if [ -s "$HEALTH_LOG" ]; then
      echo -e "${blue}----------------------------------------------------------------------------------${plain}"
      echo -e " 最近的连接事件："
      tail -n 5 "$HEALTH_LOG" | sed 's/^/   /'
    fi
    echo -e "${blue}----------------------------------------------------------------------------------${plain}"
  }

  clean_instance_processes() {
    local port="$1"
    local type="$2"

    # warp-svc 由 systemd 管理，强制结束后会被拉起并自动重连，只能通过 warp-cli 断开
    if [[ "$type" == "warp-cli" ]]; then
      stop_warp_cli_proxy
      return
    fi

    remove_proxy_service "$port"
    stop_legacy_proxy "$port" $(cat "$SBFOLDER/warp_inst_${port}/ports.conf" 2>/dev/null)
    rm -f "$SBFOLDER/usque_${port}.json"
    rm -rf "$SBFOLDER/warp_inst_${port}"
  }

  add_new_instance() {
    echo -e "\n${blue}【添加新的出站/分流规则】${plain}"
    yellow "1: 本地 WARP VPN (Usque / WARP-cli)"
    yellow "2: 多地区 Psiphon VPN / Psiphon VPN + WARP VPN"
    yellow "3: DNS 代理"
    yellow "4: SNI 反向代理"
    yellow "5: Shadowsocks 远程代理节点"
    yellow "6: WireGuard 远程代理节点"
    yellow "7: Socks5 远程代理节点"
    yellow "0: 返回"
    readp "请选择【0-7】:" sub_mode

    local inst_type=""
    local inst_country="local"
    local inst_tag=""

    if [ "$sub_mode" = "1" ]; then
      echo
      blue "请选择本地 WARP 代理方案："
      green "1. Usque (开源轻量客户端，默认，支持 MASQUE 协议)"
      green "2. WARP-cli (官方客户端，未安装时自动安装；仅支持一个实例，建议内存 1GB 以上)"
      readp "请选择【1-2】 (默认 1):" warp_choice
      warp_choice=${warp_choice:-1}
      inst_type="usque"
      if [[ "$warp_choice" == "2" ]]; then
        inst_type="warp-cli"
        # WARP-cli 全局只有一个代理端口，无法同时运行多个实例
        if grep -q '^[^|]*|warp-cli|' "$WARP_INST_FILE" 2>/dev/null; then
          red "已存在 WARP-cli 实例，WARP-cli 仅支持一个实例。如需多个 WARP 出栈，请使用 Usque 方案。"
          sleep 2
          return
        fi
      fi

    elif [ "$sub_mode" = "2" ]; then
      echo
      blue "请选择多地区代理方案："
      green "1: Psiphon VPN直连"
      green "2: Psiphon VPN + WARP VPN"
      green "0: 返回"
      readp "请选择【0-2】:" cfon_choice

      if [ "$cfon_choice" = "1" ]; then
        inst_type="psiphon"
      elif [ "$cfon_choice" = "2" ]; then
        inst_type="chain"
      else
        return
      fi

      echo '
奥地利（AT）    澳大利亚（AU）    比利时（BE）    保加利亚（BG）
加拿大（CA）    瑞士（CH）        捷克 (CZ)       德国（DE）
丹麦（DK）      爱沙尼亚（EE）    西班牙（ES）    芬兰（FI）
法国（FR）      英国（GB）        克罗地亚（HR）  匈牙利 (HU)
爱尔兰（IE）    印度（IN）        意大利 (IT)     日本（JP）
立陶宛（LT）    拉脱维亚（LV）    荷兰（NL）      挪威 (NO)
波兰（PL）      葡萄牙（PT）      罗马尼亚 (RO)   塞尔维亚（RS）
瑞典（SE）      新加坡 (SG)       斯洛伐克（SK）  美国（US）
'
      readp "输入目标国家/地区代码 (如 US、JP、SG，默认 US):" inst_country
      inst_country=${inst_country:-US}
      inst_country=$(echo "$inst_country" | tr 'a-z' 'A-Z')

    elif [ "$sub_mode" = "3" ]; then
      echo -e "\n${blue}【添加 DNS 代理服务实例】${plain}"
      readp "输入自定义 DNS 服务器 IP (例如 1.2.3.4 或 2606:4700:4700::1111): " dns_ip
      dns_ip=$(echo "$dns_ip" | tr -d '[] ')
      [[ -z "$dns_ip" ]] && red "IP 不能为空！" && return
      readp "输入 DNS 端口 (默认 53): " dns_port
      dns_port=${dns_port:-53}

      local dns_tag="dns-udp-${dns_ip}-${dns_port}"
      if ! commit_outbound "$DNS_SNI_INST_FILE" "$dns_tag" "dns|${dns_port}|$(format_uri_host "$dns_ip"):${dns_port}||${dns_tag}|running|domain|"; then
        sleep 2
        return 1
      fi
      green "DNS 代理服务 [$dns_tag] 已成功创建！请前往【主菜单 5】绑定域名分流规则。"
      sleep 2
      return

    elif [ "$sub_mode" = "4" ]; then
      echo -e "\n${blue}【添加 SNI 反向代理服务实例】${plain}"
      readp "输入分流的反代/解锁 IP (例如 154.xxx.xxx.xxx): " sni_ip
      [[ -z "$sni_ip" ]] && red "IP 不能为空！" && return

      local sni_tag="sni-hosts-${sni_ip}"
      if ! commit_outbound "$DNS_SNI_INST_FILE" "$sni_tag" "sni|443|${sni_ip}||${sni_tag}|running|domain|"; then
        sleep 2
        return 1
      fi
      green "SNI 反向代理服务 [$sni_tag] 已成功创建！请前往【主菜单 5】绑定域名分流规则。"
      sleep 2
      return

    elif [ "$sub_mode" = "5" ]; then
      echo -e "\n${blue}【添加 Shadowsocks 远程代理节点实例】${plain}"
      green "1: 粘贴 ss:// 链接一键解析导入 (推荐)"
      green "2: 手动输入配置参数 (IP/域名、端口、加密算法、密码)"
      green "0: 返回"
      readp "请选择输入方式【0-2】 (默认 1):" ss_input_mode
      ss_input_mode=${ss_input_mode:-1}

      local ss_server=""
      local ss_port=""
      local ss_method=""
      local ss_password=""
      local ss_custom_tag=""

      if [ "$ss_input_mode" = "1" ]; then
        readp "请粘贴 ss:// 链接:" ss_link_str
        [[ -z "$ss_link_str" ]] && red "链接不能为空！" && return
        
        local parsed=$(parse_ss_link "$ss_link_str")
        if [ -z "$parsed" ]; then
          red "解析 ss:// 链接失败！请检查链接格式是否正确。"
          return
        fi

        ss_server=$(echo "$parsed" | cut -d'|' -f1)
        ss_port=$(echo "$parsed" | cut -d'|' -f2)
        ss_method=$(echo "$parsed" | cut -d'|' -f3)
        ss_password=$(echo "$parsed" | cut -d'|' -f4)
        ss_custom_tag=$(echo "$parsed" | cut -d'|' -f5)

        green "解析成功："
        blue "  服务器: $ss_server"
        blue "  端口:   $ss_port"
        blue "  加密:   $ss_method"
        blue "  密码:   [已解析]"
        [[ -n "$ss_custom_tag" ]] && blue "  备注:   $ss_custom_tag"

      elif [ "$ss_input_mode" = "2" ]; then
        readp "输入远程 SS 服务器地址 (IP 或 域名): " ss_server
        [[ -z "$ss_server" ]] && red "服务器地址不能为空！" && return
        
        readp "输入远程 SS 服务器端口 (默认 8388): " ss_port
        ss_port=${ss_port:-8388}

        echo
        blue "请选择 Shadowsocks 加密方式："
        green "1: 2022-blake3-aes-128-gcm (推荐/默认)"
        green "2: aes-128-gcm"
        green "3: chacha20-ietf-poly1305"
        green "4: 2022-blake3-aes-256-gcm"
        green "5: aes-256-gcm"
        green "6: 手动输入自定义加密算法"
        readp "请选择【1-6】 (默认 1):" ss_method_choice
        ss_method_choice=${ss_method_choice:-1}
        
        ss_method="2022-blake3-aes-128-gcm"
        case "$ss_method_choice" in
          1) ss_method="2022-blake3-aes-128-gcm" ;;
          2) ss_method="aes-128-gcm" ;;
          3) ss_method="chacha20-ietf-poly1305" ;;
          4) ss_method="2022-blake3-aes-256-gcm" ;;
          5) ss_method="aes-256-gcm" ;;
          6) 
            readp "请输入自定义加密算法名称 (例如 2022-blake3-chacha20-poly1305): " ss_method
            [[ -z "$ss_method" ]] && ss_method="2022-blake3-aes-128-gcm"
            ;;
        esac

        readp "输入远程 SS 密码 / 密钥 (Password/PSK): " ss_password
        [[ -z "$ss_password" ]] && red "密码/密钥不能为空！" && return
      else
        return
      fi

      local ss_tag="ss-out-${ss_server}-${ss_port}"
      if ! commit_outbound "$SS_INST_FILE" "$ss_tag" "${ss_server}|${ss_port}|${ss_method}|${ss_password}|${ss_tag}|running"; then
        sleep 2
        return 1
      fi
      green "Shadowsocks 代理服务 [$ss_tag] 已成功创建！请前往【主菜单 5】绑定域名分流规则。"
      sleep 2
      return

    elif [ "$sub_mode" = "6" ]; then
      echo -e "\n${blue}【添加 WireGuard 远程代理节点实例】${plain}"
      green "1: 导入服务器已有的 WireGuard 配置文件 (.conf) (推荐)"
      green "2: 手动输入配置参数 (PrivateKey, Address, Endpoint, PublicKey)"
      green "0: 返回"
      readp "请选择输入方式【0-2】 (默认 1):" wg_input_mode
      wg_input_mode=${wg_input_mode:-1}

      local wg_pvk=""
      local wg_addrs=""
      local wg_pbk=""
      local wg_endpoint=""
      local wg_psk=""
      local wg_reserved=""

      if [ "$wg_input_mode" = "1" ]; then
        readp "请输入 WireGuard 配置文件路径 (例如: /var/Wireguard.conf): " wg_conf_path
        [[ -z "$wg_conf_path" ]] && red "路径不能为空！" && return
        
        if [ ! -f "$wg_conf_path" ]; then
          red "错误: 未找到文件 $wg_conf_path，请检查路径与文件名是否正确！"
          return
        fi

        local parsed=$(parse_wg_conf "$wg_conf_path")
        if [ -z "$parsed" ]; then
          red "解析 WireGuard 配置文件失败！请检查文件格式是否为标准 WireGuard .conf 格式。"
          return
        fi

        wg_endpoint=$(echo "$parsed" | cut -d'|' -f1)
        wg_pvk=$(echo "$parsed" | cut -d'|' -f2)
        wg_addrs=$(echo "$parsed" | cut -d'|' -f3)
        wg_pbk=$(echo "$parsed" | cut -d'|' -f4)
        wg_psk=$(echo "$parsed" | cut -d'|' -f5)
        wg_reserved=$(echo "$parsed" | cut -d'|' -f6)

        green "解析成功："
        blue "  Endpoint:  $wg_endpoint"
        blue "  Address:   $wg_addrs"
        blue "  PublicKey: $wg_pbk"

      elif [ "$wg_input_mode" = "2" ]; then
        readp "输入客户端 PrivateKey: " wg_pvk
        [[ -z "$wg_pvk" ]] && red "PrivateKey 不能为空！" && return

        readp "输入客户端 Address (例如 10.0.0.2/32,fd00::2/128): " wg_addrs
        [[ -z "$wg_addrs" ]] && red "Address 不能为空！" && return

        readp "输入服务端 Endpoint (IP:端口 或 域名:端口, 例如 1.2.3.4:51820): " wg_endpoint
        [[ -z "$wg_endpoint" ]] && red "Endpoint 不能为空！" && return

        readp "输入服务端 PublicKey: " wg_pbk
        [[ -z "$wg_pbk" ]] && red "PublicKey 不能为空！" && return

        readp "输入 PresharedKey (可选，回车跳过): " wg_psk
      else
        return
      fi

      local clean_ep=$(echo "$wg_endpoint" | tr ':' '-')
      local wg_tag="wg-out-${clean_ep}"
      if ! commit_outbound "$WG_INST_FILE" "$wg_tag" "${wg_endpoint}|${wg_pvk}|${wg_addrs}|${wg_pbk}|${wg_psk}|${wg_reserved}|${wg_tag}|running"; then
        sleep 2
        return 1
      fi
      green "WireGuard 代理服务 [$wg_tag] 已成功创建！请前往【主菜单 5】绑定域名分流规则。"
      sleep 2
      return

    elif [ "$sub_mode" = "7" ]; then
      echo -e "\n${blue}【添加 Socks5 远程代理节点实例】${plain}"
      green "1: 粘贴 socks5:// 链接一键解析导入 (推荐)"
      green "2: 手动输入配置参数 (IP/域名、端口、用户名、密码)"
      green "0: 返回"
      readp "请选择输入方式【0-2】 (默认 1):" s5_input_mode
      s5_input_mode=${s5_input_mode:-1}

      local s5_server=""
      local s5_port=""
      local s5_user=""
      local s5_password=""
      local s5_custom_tag=""

      if [ "$s5_input_mode" = "1" ]; then
        readp "请粘贴 socks5:// 或 socks:// 链接:" s5_link_str
        [[ -z "$s5_link_str" ]] && red "链接不能为空！" && return
        
        local parsed=$(parse_socks5_link "$s5_link_str")
        if [ -z "$parsed" ]; then
          red "解析 Socks5 链接失败！请检查链接格式是否正确。"
          return
        fi

        s5_server=$(echo "$parsed" | cut -d'|' -f1)
        s5_port=$(echo "$parsed" | cut -d'|' -f2)
        s5_user=$(echo "$parsed" | cut -d'|' -f3)
        s5_password=$(echo "$parsed" | cut -d'|' -f4)
        s5_custom_tag=$(echo "$parsed" | cut -d'|' -f5)

        green "解析成功："
        blue "  服务器: $s5_server"
        blue "  端口:   $s5_port"
        [[ -n "$s5_user" ]] && blue "  用户名: $s5_user" || blue "  用户名: (无)"
        [[ -n "$s5_password" ]] && blue "  密码:   [已解析]" || blue "  密码:   (无)"
        [[ -n "$s5_custom_tag" ]] && blue "  备注:   $s5_custom_tag"

      elif [ "$s5_input_mode" = "2" ]; then
        readp "输入远程 Socks5 服务器地址 (IP 或 域名): " s5_server
        [[ -z "$s5_server" ]] && red "服务器地址不能为空！" && return
        
        readp "输入远程 Socks5 服务器端口 (默认 1080): " s5_port
        s5_port=${s5_port:-1080}

        readp "输入认证用户名 (可选，无则回车跳过): " s5_user
        readp "输入认证密码 (可选，无则回车跳过): " s5_password
      else
        return
      fi

      local clean_server=$(echo "$s5_server" | tr ':' '-' | tr -d '[]')
      local s5_tag="socks5-out-${clean_server}-${s5_port}"
      if [ -s "$SOCKS5_INST_FILE" ] && grep -q "|${s5_tag}|" "$SOCKS5_INST_FILE"; then
        s5_tag="${s5_tag}-$(date +%s)"
      fi

      if ! commit_outbound "$SOCKS5_INST_FILE" "$s5_tag" "${s5_server}|${s5_port}|${s5_user}|${s5_password}|${s5_tag}|running"; then
        sleep 2
        return 1
      fi
      green "Socks5 代理服务 [$s5_tag] 已成功创建！请前往【主菜单 5】绑定域名分流规则。"
      sleep 2
      return
    else
      return
    fi

    local rec_port=$(find_free_port 40000)
    readp "自定义该实例 Socks5 监听端口（默认推荐 $rec_port）：" inst_port
    inst_port=${inst_port:-$rec_port}

    until [[ "$inst_port" =~ ^[1-9][0-9]{0,4}$ && "$inst_port" -le 65535 ]] && ! port_in_use "$inst_port"; do
      yellow "端口 $inst_port 无效、被占用或已分配给其他实例，请重新输入端口"
      readp "自定义端口 (回车使用 $rec_port):" inst_port
      inst_port=${inst_port:-$rec_port}
    done

    inst_tag="socks-${inst_type}"
    [[ "$inst_country" != "NONE" ]] && inst_tag="socks-${inst_type}-${inst_country}-${inst_port}" || inst_tag="socks-${inst_type}-${inst_port}"

    green "正在启动代理实例 (端口: $inst_port, 类型: $inst_type)..."

    case "$inst_type" in
      usque)
        if ! ensure_usque || ! register_usque "$SBFOLDER/usque_${inst_port}.json"; then
          sleep 2
          return 1
        fi
        install_proxy_service "$inst_port" usque "$inst_country"
        ;;
      warp-cli)
        if ! start_warp_cli_proxy "$inst_port"; then
          sleep 2
          return 1
        fi
        ;;
      psiphon)
        if ! ensure_warp_plus; then
          sleep 2
          return 1
        fi
        install_proxy_service "$inst_port" psiphon "$inst_country"
        ;;
      chain)
        local inst_usque_conf="$SBFOLDER/usque_${inst_port}.json"
        if ! ensure_usque || ! ensure_warp_plus || ! ensure_gost || ! register_usque "$inst_usque_conf"; then
          sleep 2
          return 1
        fi
        jq '.endpoint_h2_v4 = "127.0.0.1" | .endpoint_h2_v6 = "::1"' "$inst_usque_conf" > "$inst_usque_conf.tmp" && mv -f "$inst_usque_conf.tmp" "$inst_usque_conf"

        mkdir -p "$SBFOLDER/warp_inst_${inst_port}"
        echo "$(find_free_port 50000) $(find_free_port 12345)" > "$SBFOLDER/warp_inst_${inst_port}/ports.conf"
        install_proxy_service "$inst_port" chain "$inst_country"
        ;;
    esac

    green "正在检测实例 IP 连通性，最多等待 90 秒..."
    local check_ip="" wait_start=$SECONDS
    while [ $((SECONDS - wait_start)) -lt 90 ]; do
      check_ip=$(curl -sm6 -x "socks5h://127.0.0.1:$inst_port" ifconfig.me 2>/dev/null)
      # 域名解析异常 (如上级网络使用 fake-ip) 不代表隧道不通，改用 IP 直接访问再确认一次
      [[ -z "$check_ip" ]] && check_ip=$(curl -sm6 -x "socks5://127.0.0.1:$inst_port" https://1.1.1.1/cdn-cgi/trace 2>/dev/null | sed -n 's/^ip=//p')
      [[ -n "$check_ip" ]] && break
      sleep 2
    done
    if [[ -z "$check_ip" ]]; then
      red "错误：实例启动超时或 IP 获取失败！已被直接清理，不保存该出站记录。"
      if [ -f "/etc/systemd/system/sb-proxy-$inst_port.service" ]; then
        yellow "最近日志："
        journalctl -u "sb-proxy-$inst_port" -n 8 -o cat --no-pager 2>/dev/null | cut -c1-200
      elif [ -f "$SBFOLDER/warp_inst_${inst_port}/run.log" ]; then
        yellow "最近日志："
        tail -n 8 "$SBFOLDER/warp_inst_${inst_port}/run.log" | cut -c1-200
      fi
      clean_instance_processes "$inst_port" "$inst_type"
      if ! systemctl is-active --quiet sing-box 2>/dev/null; then
        restartsb >/dev/null 2>&1 || true
      fi
      sleep 2
      return 1
    else
      green "实例获取出口 IP 成功：$check_ip"
      if ! commit_outbound "$WARP_INST_FILE" "$inst_tag" "${inst_port}|${inst_type}|${inst_country}|${inst_tag}|running"; then
        clean_instance_processes "$inst_port" "$inst_type"
        sleep 2
        return 1
      fi
      mkdir -p "$HEALTH_DIR"
      echo "ok|0|0|$(date +%s)" > "$HEALTH_DIR/$inst_port"
      sync_health_service
      green "代理实例 [$inst_tag] 已成功创建并写入 Sing-Box 出站！"
      sleep 2
    fi
  }

  remove_instance() {
    list_warp_instances
    local total_socks=0
    local total_socks5=0
    local total_ss=0
    local total_wg=0
    local total_dns_sni=0
    [[ -s "$WARP_INST_FILE" ]] && total_socks=$(grep -c '|' "$WARP_INST_FILE")
    [[ -s "$SOCKS5_INST_FILE" ]] && total_socks5=$(grep -c '|' "$SOCKS5_INST_FILE")
    [[ -s "$SS_INST_FILE" ]] && total_ss=$(grep -c '|' "$SS_INST_FILE")
    [[ -s "$WG_INST_FILE" ]] && total_wg=$(grep -c '|' "$WG_INST_FILE")
    [[ -s "$DNS_SNI_INST_FILE" ]] && total_dns_sni=$(grep -c '|' "$DNS_SNI_INST_FILE")
    local total_count=$((total_socks + total_socks5 + total_ss + total_wg + total_dns_sni))

    if [[ $total_count -eq 0 ]]; then
      return
    fi

    readp "请输入要删除/停止的实例序号：" del_idx
    [[ -z "$del_idx" ]] && return

    if ! [[ "$del_idx" =~ ^[0-9]+$ ]] || [ "$del_idx" -lt 1 ] || [ "$del_idx" -gt "$total_count" ]; then
      red "无效的序号！"
      return
    fi

    local pre_del_tag=""
    if [ "$del_idx" -le "$total_socks" ]; then
      pre_del_tag=$(sed -n "${del_idx}p" "$WARP_INST_FILE" | cut -d'|' -f4)
    elif [ "$del_idx" -le $((total_socks + total_socks5)) ]; then
      local s5_idx=$((del_idx - total_socks))
      pre_del_tag=$(sed -n "${s5_idx}p" "$SOCKS5_INST_FILE" | cut -d'|' -f5)
    elif [ "$del_idx" -le $((total_socks + total_socks5 + total_ss)) ]; then
      local ss_idx=$((del_idx - total_socks - total_socks5))
      pre_del_tag=$(sed -n "${ss_idx}p" "$SS_INST_FILE" | cut -d'|' -f5)
    elif [ "$del_idx" -le $((total_socks + total_socks5 + total_ss + total_wg)) ]; then
      local wg_idx=$((del_idx - total_socks - total_socks5 - total_ss))
      pre_del_tag=$(sed -n "${wg_idx}p" "$WG_INST_FILE" | cut -d'|' -f7)
    else
      local dns_sni_idx=$((del_idx - total_socks - total_socks5 - total_ss - total_wg))
      pre_del_tag=$(sed -n "${dns_sni_idx}p" "$DNS_SNI_INST_FILE" | cut -d'|' -f5)
    fi

    local confirm_del=""
    if [[ -n "$pre_del_tag" ]]; then
      readp "确认要停止并删除编号 [$del_idx] ($pre_del_tag) 的出栈吗？[y/N] (默认否):" confirm_del
    else
      readp "确认要停止并删除编号 [$del_idx] 的出栈吗？[y/N] (默认否):" confirm_del
    fi

    if [[ ! "$confirm_del" =~ ^[Yy]$ ]]; then
      red "已取消删除。"
      sleep 1
      return
    fi

    if [ "$del_idx" -le "$total_socks" ]; then
      local target_line=$(sed -n "${del_idx}p" "$WARP_INST_FILE")
      local del_port=$(echo "$target_line" | cut -d'|' -f1)
      local del_type=$(echo "$target_line" | cut -d'|' -f2)
      local del_tag=$(echo "$target_line" | cut -d'|' -f4)

      green "正在停止端口 $del_port (Tag: $del_tag) 上的代理进程..."
      clean_instance_processes "$del_port" "$del_type"
      sed -i "${del_idx}d" "$WARP_INST_FILE"
      rm -f "$HEALTH_DIR/$del_port"
      sync_health_service
      jq --arg ob "$del_tag" '.route.rules = [.route.rules[] | select(.outbound != $ob)]' "$SBFOLDER/sb.json" > /tmp/sb.json 2>/dev/null && mv /tmp/sb.json "$SBFOLDER/sb.json"
      green "实例 [$del_tag] 已成功停止并删除！"
    elif [ "$del_idx" -le $((total_socks + total_socks5)) ]; then
      local s5_idx=$((del_idx - total_socks))
      local target_line=$(sed -n "${s5_idx}p" "$SOCKS5_INST_FILE")
      local del_tag=$(echo "$target_line" | cut -d'|' -f5)
      sed -i "${s5_idx}d" "$SOCKS5_INST_FILE"
      jq --arg ob "$del_tag" '.route.rules = [.route.rules[] | select(.outbound != $ob)]' "$SBFOLDER/sb.json" > /tmp/sb.json 2>/dev/null && mv /tmp/sb.json "$SBFOLDER/sb.json"
      green "Socks5 实例 [$del_tag] 已成功删除！"
    elif [ "$del_idx" -le $((total_socks + total_socks5 + total_ss)) ]; then
      local ss_idx=$((del_idx - total_socks - total_socks5))
      local target_line=$(sed -n "${ss_idx}p" "$SS_INST_FILE")
      local del_tag=$(echo "$target_line" | cut -d'|' -f5)
      sed -i "${ss_idx}d" "$SS_INST_FILE"
      jq --arg ob "$del_tag" '.route.rules = [.route.rules[] | select(.outbound != $ob)]' "$SBFOLDER/sb.json" > /tmp/sb.json 2>/dev/null && mv /tmp/sb.json "$SBFOLDER/sb.json"
      green "Shadowsocks 实例 [$del_tag] 已成功删除！"
    elif [ "$del_idx" -le $((total_socks + total_socks5 + total_ss + total_wg)) ]; then
      local wg_idx=$((del_idx - total_socks - total_socks5 - total_ss))
      local target_line=$(sed -n "${wg_idx}p" "$WG_INST_FILE")
      local del_tag=$(echo "$target_line" | cut -d'|' -f7)
      sed -i "${wg_idx}d" "$WG_INST_FILE"
      jq --arg ob "$del_tag" '.route.rules = [.route.rules[] | select(.outbound != $ob)]' "$SBFOLDER/sb.json" > /tmp/sb.json 2>/dev/null && mv /tmp/sb.json "$SBFOLDER/sb.json"
      green "WireGuard 实例 [$del_tag] 已成功删除！"
    else
      local dns_sni_idx=$((del_idx - total_socks - total_socks5 - total_ss - total_wg))
      local target_line=$(sed -n "${dns_sni_idx}p" "$DNS_SNI_INST_FILE")
      local del_tag=$(echo "$target_line" | cut -d'|' -f5)
      sed -i "${dns_sni_idx}d" "$DNS_SNI_INST_FILE"
      green "分流规则 [$del_tag] 已成功删除！"
    fi

    rebuild_singbox_outbounds
    restartsb
    sleep 2
  }

test_socks5_204() {
  local s5_tag="$1"
  local clean_json=$(strip_json_comments "$SBFOLDER/sb.json")
  local s5_outbound=$(echo "$clean_json" | jq --arg tag "$s5_tag" '.outbounds[]? | select(.tag == $tag)' 2>/dev/null)
  if [ -z "$s5_outbound" ] || [ "$s5_outbound" = "null" ]; then
    echo "未配置 ($s5_tag)"
    return
  fi

  local sb_bin=""
  if [ -f "$SBFOLDER/sing-box" ]; then
    sb_bin="$SBFOLDER/sing-box"
  elif command -v sing-box >/dev/null 2>&1; then
    sb_bin="sing-box"
  elif [ -f "/var/Sing-Box-DuolaD/sing-box" ]; then
    sb_bin="/var/Sing-Box-DuolaD/sing-box"
  fi

  if [ -z "$sb_bin" ]; then
    echo "未知 (未找到 sing-box 内核)"
    return
  fi

  cat <<EOF > /tmp/sb_s5_test.json
{
  "log": { "disabled": true, "level": "warn" },
  "inbounds": [
    {
      "type": "socks",
      "tag": "socks-test",
      "listen": "127.0.0.1",
      "listen_port": 49154
    }
  ],
  "outbounds": [
    $s5_outbound,
    {
      "type": "direct",
      "tag": "direct"
    }
  ],
  "route": {
    "rules": [
      {
        "outbound": "$s5_tag"
      }
    ]
  }
}
EOF

  "$sb_bin" run -c /tmp/sb_s5_test.json > /tmp/sb_s5_test.log 2>&1 &
  local test_pid=$!
  sleep 1.2

  local http_code=$(curl -s4m4 -o /dev/null -w "%{http_code}" --socks5 127.0.0.1:49154 https://www.google.com/generate_204 2>/dev/null)
  if [ "$http_code" != "204" ]; then
    http_code=$(curl -s6m4 -o /dev/null -w "%{http_code}" --socks5 127.0.0.1:49154 https://www.google.com/generate_204 2>/dev/null)
  fi

  kill -9 $test_pid >/dev/null 2>&1
  wait $test_pid 2>/dev/null

  if [ "$http_code" = "204" ]; then
    rm -f /tmp/sb_s5_test.json /tmp/sb_s5_test.log
    echo "HTTP 204 (连通成功)"
  else
    local err_hint=""
    if [ -f /tmp/sb_s5_test.log ]; then
      err_hint=$(grep -Ei "error|fail|invalid|FATAL" /tmp/sb_s5_test.log | tail -n 1)
    fi
    rm -f /tmp/sb_s5_test.json /tmp/sb_s5_test.log
    if [ -n "$err_hint" ]; then
      echo "失败 (HTTP ${http_code:-000} / $err_hint)"
    else
      echo "失败 (HTTP ${http_code:-000} / 无法连通)"
    fi
  fi
}

test_wg_custom_204() {
  local wg_tag="$1"
  local clean_json=$(strip_json_comments "$SBFOLDER/sb.json")
  local wg_endpoint=$(echo "$clean_json" | jq --arg tag "$wg_tag" '.outbounds[]? | select(.tag == $tag)' 2>/dev/null)
  if [ -z "$wg_endpoint" ] || [ "$wg_endpoint" = "null" ]; then
    wg_endpoint=$(echo "$clean_json" | jq --arg tag "$wg_tag" '.endpoints[]? | select(.tag == $tag)' 2>/dev/null)
  fi
  if [ -z "$wg_endpoint" ] || [ "$wg_endpoint" = "null" ]; then
    echo "未配置 ($wg_tag)"
    return
  fi

  local sb_bin=""
  if [ -f "$SBFOLDER/sing-box" ]; then
    sb_bin="$SBFOLDER/sing-box"
  elif command -v sing-box >/dev/null 2>&1; then
    sb_bin="sing-box"
  elif [ -f "/var/Sing-Box-DuolaD/sing-box" ]; then
    sb_bin="/var/Sing-Box-DuolaD/sing-box"
  fi

  if [ -z "$sb_bin" ]; then
    echo "未知 (未找到 sing-box 内核)"
    return
  fi

  cat <<EOF > /tmp/sb_wg_test.json
{
  "log": { "disabled": true, "level": "warn" },
  "inbounds": [
    {
      "type": "socks",
      "tag": "socks-test",
      "listen": "127.0.0.1",
      "listen_port": 49153
    }
  ],
  "endpoints": [
    $wg_endpoint
  ],
  "outbounds": [
    {
      "type": "direct",
      "tag": "direct"
    }
  ],
  "route": {
    "rules": [
      {
        "outbound": "$wg_tag"
      }
    ]
  }
}
EOF

  "$sb_bin" run -c /tmp/sb_wg_test.json > /tmp/sb_wg_test.log 2>&1 &
  local test_pid=$!
  sleep 1.8

  local http_code=$(curl -s4m4 -o /dev/null -w "%{http_code}" --socks5 127.0.0.1:49153 https://www.google.com/generate_204 2>/dev/null)
  if [ "$http_code" != "204" ]; then
    http_code=$(curl -s6m4 -o /dev/null -w "%{http_code}" --socks5 127.0.0.1:49153 https://www.google.com/generate_204 2>/dev/null)
  fi

  kill -9 $test_pid >/dev/null 2>&1
  wait $test_pid 2>/dev/null

  if [ "$http_code" = "204" ]; then
    rm -f /tmp/sb_wg_test.json /tmp/sb_wg_test.log
    echo "HTTP 204 (连通成功)"
  else
    local err_hint=""
    if [ -f /tmp/sb_wg_test.log ]; then
      err_hint=$(grep -Ei "error|fail|invalid|FATAL" /tmp/sb_wg_test.log | tail -n 1)
    fi
    rm -f /tmp/sb_wg_test.json /tmp/sb_wg_test.log
    if [ -n "$err_hint" ]; then
      echo "失败 (HTTP ${http_code:-000} / $err_hint)"
    else
      echo "失败 (HTTP ${http_code:-000} / 无法连通)"
    fi
  fi
}

  test_outbound_connectivity() {
    local socks_list=()
    local tag_list=()
    local type_list=()
    local target_list=()
    local count=0

    if [ -s "$WARP_INST_FILE" ]; then
      while IFS='|' read -r i_port i_type i_country i_tag i_status; do
        [ -z "$i_port" ] && continue
        count=$((count + 1))
        socks_list+=("$i_port")
        tag_list+=("$i_tag")
        local t_str="Socks5"
        [[ "$i_type" != "NONE" && -n "$i_type" ]] && t_str="Socks5($i_type)"
        type_list+=("$t_str")
        target_list+=("端口: $i_port")
      done < "$WARP_INST_FILE"
    fi

    if [ -s "$SOCKS5_INST_FILE" ]; then
      while IFS='|' read -r s_server s_port s_user s_pass s_tag s_status; do
        [ -z "$s_server" ] && continue
        count=$((count + 1))
        socks_list+=("s5_${s_tag}")
        tag_list+=("$s_tag")
        type_list+=("Socks5")
        target_list+=("目标: ${s_server}:${s_port}")
      done < "$SOCKS5_INST_FILE"
    fi

    if [ -s "$SS_INST_FILE" ]; then
      while IFS='|' read -r s_server s_port s_method s_password s_tag s_status; do
        [ -z "$s_server" ] && continue
        count=$((count + 1))
        socks_list+=("ss_${s_tag}")
        tag_list+=("$s_tag")
        type_list+=("Shadowsocks")
        target_list+=("目标: ${s_server}:${s_port}")
      done < "$SS_INST_FILE"
    fi

    if [ -s "$WG_INST_FILE" ]; then
      while IFS='|' read -r w_endpoint w_pvk w_addrs w_pbk w_psk w_res w_tag w_status; do
        [ -z "$w_endpoint" ] && continue
        count=$((count + 1))
        socks_list+=("wg_${w_tag}")
        tag_list+=("$w_tag")
        type_list+=("WireGuard")
        target_list+=("目标: ${w_endpoint}")
      done < "$WG_INST_FILE"
    fi

    if [ -s "$DNS_SNI_INST_FILE" ]; then
      while IFS='|' read -r r_mode r_port r_target r_domains r_tag r_status r_rule_type; do
        [ -z "$r_mode" ] && continue
        count=$((count + 1))
        socks_list+=("dns_${r_tag}")
        tag_list+=("$r_tag")
        local display_type="DNS代理"
        [[ "$r_mode" == "sni" ]] && display_type="SNI反代"
        type_list+=("$display_type")
        target_list+=("目标: $r_target")
      done < "$DNS_SNI_INST_FILE"
    fi

    if [ $count -eq 0 ]; then
      echo
      yellow "当前暂无已启动的出站代理节点可供测试！"
      sleep 2
      return
    fi

    while true; do
      echo
      echo -e "${blue}==================================================================================${plain}"
      echo -e "${blue}【出站连通性测试 (https://www.google.com/generate_204)】${plain}"
      echo
      for ((i=0; i<count; i++)); do
        local idx=$((i + 1))
        local target_str="${target_list[$i]}"
        local tag_str="Tag: ${tag_list[$i]}"
        [[ ${#target_str} -gt 28 ]] && target_str="${target_str:0:25}..."
        [[ ${#tag_str} -gt 28 ]] && tag_str="${tag_str:0:25}..."
        printf " ${green}[%-2d]${plain}  %-16s  %-28s  %-28s\n" "$idx" "${type_list[$i]}" "$target_str" "$tag_str"
      done
      echo -e "${blue}----------------------------------------------------------------------------------${plain}"
      echo -e " ${yellow}[ A]  测试所有出栈 (全测)${plain}"
      echo -e " ${yellow}[ 0]  返回上层${plain}"
      echo -e "${blue}==================================================================================${plain}"
      readp "请输入要测试的出栈编号 [1-${count}] 或 A (全测)，返回输入 0：" t_choice

      if [ "$t_choice" = "0" ] || [ -z "$t_choice" ]; then
        break
      elif [[ "$t_choice" =~ ^[Aa]$ ]]; then
        echo
        green "正在对所有 $count 个出栈进行连通性测试..."
        echo
        for ((i=0; i<count; i++)); do
          local p="${socks_list[$i]}"
          local t="${tag_list[$i]}"
          echo -n -e "测试 [${t}] ... "
          if [[ "$p" == "dns_"* ]]; then
            yellow "跳过 (DNS/SNI 不支持 HTTP 204 测试)"
          elif [[ "$p" == "s5_"* ]]; then
            local test_res=$(test_socks5_204 "$t")
            if [[ "$test_res" == *"204"* ]]; then
              green "$test_res"
            else
              red "$test_res"
            fi
          elif [[ "$p" == "ss_"* ]]; then
            local test_res=$(test_ss_204 "$t")
            if [[ "$test_res" == *"204"* ]]; then
              green "$test_res"
            else
              red "$test_res"
            fi
          elif [[ "$p" == "wg_"* ]]; then
            local test_res=$(test_wg_custom_204 "$t")
            if [[ "$test_res" == *"204"* ]]; then
              green "$test_res"
            else
              red "$test_res"
            fi
          else
            local http_code=$(curl -s4m5 -o /dev/null -w "%{http_code}" --socks5 "127.0.0.1:$p" https://www.google.com/generate_204 2>/dev/null)
            if [ "$http_code" != "204" ]; then
              http_code=$(curl -s6m5 -o /dev/null -w "%{http_code}" --socks5 "127.0.0.1:$p" https://www.google.com/generate_204 2>/dev/null)
            fi
            if [ "$http_code" = "204" ]; then
              green "HTTP 204 (连通成功)"
            else
              red "失败 (HTTP ${http_code:-000} / 无法连通)"
            fi
          fi
        done
        echo
        readp "测试完毕，按回车键继续..." temp_input
      elif [[ "$t_choice" =~ ^[0-9]+$ ]] && [ "$t_choice" -ge 1 ] && [ "$t_choice" -le "$count" ]; then
        local i=$((t_choice - 1))
        local p="${socks_list[$i]}"
        local t="${tag_list[$i]}"
        echo
        echo -n -e "正在测试 [${t}] ... "
        if [[ "$p" == "dns_"* ]] || [[ "$p" == "sni_"* ]]; then
          yellow "跳过 (DNS/SNI 不支持 HTTP 204 测试)"
        elif [[ "$p" == "s5_"* ]]; then
          local test_res=$(test_socks5_204 "$t")
          if [[ "$test_res" == *"204"* ]]; then
            green "$test_res"
          else
            red "$test_res"
          fi
        elif [[ "$p" == "ss_"* ]]; then
          local test_res=$(test_ss_204 "$t")
          if [[ "$test_res" == *"204"* ]]; then
            green "$test_res"
          else
            red "$test_res"
          fi
        elif [[ "$p" == "wg_"* ]]; then
          local test_res=$(test_wg_custom_204 "$t")
          if [[ "$test_res" == *"204"* ]]; then
            green "$test_res"
          else
            red "$test_res"
          fi
        else
          local http_code=$(curl -s4m5 -o /dev/null -w "%{http_code}" --socks5 "127.0.0.1:$p" https://www.google.com/generate_204 2>/dev/null)
          if [ "$http_code" != "204" ]; then
            http_code=$(curl -s6m5 -o /dev/null -w "%{http_code}" --socks5 "127.0.0.1:$p" https://www.google.com/generate_204 2>/dev/null)
          fi
          if [ "$http_code" = "204" ]; then
            green "HTTP 204 (连通成功)"
          else
            red "失败 (HTTP ${http_code:-000} / 无法连通)"
          fi
        fi
        echo
        readp "测试完毕，按回车键继续..." temp_input
      else
        red "无效的选项！"
        sleep 1
      fi
    done
  }

  test_socks5_ip() {
    local s5_tag="$1"
    local clean_json=$(strip_json_comments "$SBFOLDER/sb.json")
    local s5_outbound=$(echo "$clean_json" | jq --arg tag "$s5_tag" '.outbounds[]? | select(.tag == $tag)' 2>/dev/null)
    if [ -z "$s5_outbound" ] || [ "$s5_outbound" = "null" ]; then
      echo -e "  ├── IPv4 出口: ${red}未配置 ($s5_tag)${plain}"
      echo -e "  └── IPv6 出口: ${red}未配置 ($s5_tag)${plain}"
      return
    fi

    local sb_bin=""
    if [ -f "$SBFOLDER/sing-box" ]; then
      sb_bin="$SBFOLDER/sing-box"
    elif command -v sing-box >/dev/null 2>&1; then
      sb_bin="sing-box"
    elif [ -f "/var/Sing-Box-DuolaD/sing-box" ]; then
      sb_bin="/var/Sing-Box-DuolaD/sing-box"
    fi

    if [ -z "$sb_bin" ]; then
      echo -e "  ├── IPv4 出口: ${red}未找到 sing-box 内核${plain}"
      echo -e "  └── IPv6 出口: ${red}未找到 sing-box 内核${plain}"
      return
    fi

    cat <<EOF > /tmp/sb_s5_test.json
{
  "log": { "disabled": true, "level": "warn" },
  "inbounds": [
    {
      "type": "socks",
      "tag": "socks-test",
      "listen": "127.0.0.1",
      "listen_port": 49154
    }
  ],
  "outbounds": [
    $s5_outbound,
    {
      "type": "direct",
      "tag": "direct"
    }
  ],
  "route": {
    "rules": [
      {
        "outbound": "$s5_tag"
      }
    ]
  }
}
EOF

    "$sb_bin" run -c /tmp/sb_s5_test.json > /tmp/sb_s5_test.log 2>&1 &
    local test_pid=$!
    sleep 1.2

    check_proxy_ip_info 49154

    kill -9 $test_pid >/dev/null 2>&1
    wait $test_pid 2>/dev/null
    rm -f /tmp/sb_s5_test.json /tmp/sb_s5_test.log
  }

  test_ss_ip() {
    local ss_tag="$1"
    local clean_json=$(strip_json_comments "$SBFOLDER/sb.json")
    local ss_outbound=$(echo "$clean_json" | jq --arg tag "$ss_tag" '.outbounds[]? | select(.tag == $tag)' 2>/dev/null)
    if [ -z "$ss_outbound" ] || [ "$ss_outbound" = "null" ]; then
      echo -e "  ├── IPv4 出口: ${red}未配置 ($ss_tag)${plain}"
      echo -e "  └── IPv6 出口: ${red}未配置 ($ss_tag)${plain}"
      return
    fi

    local sb_bin=""
    if [ -f "$SBFOLDER/sing-box" ]; then
      sb_bin="$SBFOLDER/sing-box"
    elif command -v sing-box >/dev/null 2>&1; then
      sb_bin="sing-box"
    elif [ -f "/var/Sing-Box-DuolaD/sing-box" ]; then
      sb_bin="/var/Sing-Box-DuolaD/sing-box"
    fi

    if [ -z "$sb_bin" ]; then
      echo -e "  ├── IPv4 出口: ${red}未找到 sing-box 内核${plain}"
      echo -e "  └── IPv6 出口: ${red}未找到 sing-box 内核${plain}"
      return
    fi

    cat <<EOF > /tmp/sb_ss_test.json
{
  "log": { "disabled": true, "level": "warn" },
  "inbounds": [
    {
      "type": "socks",
      "tag": "socks-test",
      "listen": "127.0.0.1",
      "listen_port": 49152
    }
  ],
  "outbounds": [
    $ss_outbound,
    {
      "type": "direct",
      "tag": "direct"
    }
  ],
  "route": {
    "rules": [
      {
        "outbound": "$ss_tag"
      }
    ]
  }
}
EOF

    "$sb_bin" run -c /tmp/sb_ss_test.json > /tmp/sb_ss_test.log 2>&1 &
    local test_pid=$!
    sleep 1.2

    check_proxy_ip_info 49152

    kill -9 $test_pid >/dev/null 2>&1
    wait $test_pid 2>/dev/null
    rm -f /tmp/sb_ss_test.json /tmp/sb_ss_test.log
  }

  test_wg_custom_ip() {
    local wg_tag="$1"
    local clean_json=$(strip_json_comments "$SBFOLDER/sb.json")
    local wg_endpoint=$(echo "$clean_json" | jq --arg tag "$wg_tag" '.outbounds[]? | select(.tag == $tag)' 2>/dev/null)
    if [ -z "$wg_endpoint" ] || [ "$wg_endpoint" = "null" ]; then
      wg_endpoint=$(echo "$clean_json" | jq --arg tag "$wg_tag" '.endpoints[]? | select(.tag == $tag)' 2>/dev/null)
    fi
    if [ -z "$wg_endpoint" ] || [ "$wg_endpoint" = "null" ]; then
      echo -e "  ├── IPv4 出口: ${red}未配置 ($wg_tag)${plain}"
      echo -e "  └── IPv6 出口: ${red}未配置 ($wg_tag)${plain}"
      return
    fi

    local sb_bin=""
    if [ -f "$SBFOLDER/sing-box" ]; then
      sb_bin="$SBFOLDER/sing-box"
    elif command -v sing-box >/dev/null 2>&1; then
      sb_bin="sing-box"
    elif [ -f "/var/Sing-Box-DuolaD/sing-box" ]; then
      sb_bin="/var/Sing-Box-DuolaD/sing-box"
    fi

    if [ -z "$sb_bin" ]; then
      echo -e "  ├── IPv4 出口: ${red}未找到 sing-box 内核${plain}"
      echo -e "  └── IPv6 出口: ${red}未找到 sing-box 内核${plain}"
      return
    fi

    cat <<EOF > /tmp/sb_wg_test.json
{
  "log": { "disabled": true, "level": "warn" },
  "inbounds": [
    {
      "type": "socks",
      "tag": "socks-test",
      "listen": "127.0.0.1",
      "listen_port": 49153
    }
  ],
  "endpoints": [
    $wg_endpoint
  ],
  "outbounds": [
    {
      "type": "direct",
      "tag": "direct"
    }
  ],
  "route": {
    "rules": [
      {
        "outbound": "$wg_tag"
      }
    ]
  }
}
EOF

    "$sb_bin" run -c /tmp/sb_wg_test.json > /tmp/sb_wg_test.log 2>&1 &
    local test_pid=$!
    sleep 1.8

    check_proxy_ip_info 49153

    kill -9 $test_pid >/dev/null 2>&1
    wait $test_pid 2>/dev/null
    rm -f /tmp/sb_wg_test.json /tmp/sb_wg_test.log
  }

  test_outbound_ip_menu() {
    local socks_list=()
    local tag_list=()
    local type_list=()
    local target_list=()
    local count=0

    if [ -s "$WARP_INST_FILE" ]; then
      while IFS='|' read -r i_port i_type i_country i_tag i_status; do
        [ -z "$i_port" ] && continue
        count=$((count + 1))
        socks_list+=("$i_port")
        tag_list+=("$i_tag")
        local t_str="Socks5"
        [[ "$i_type" != "NONE" && -n "$i_type" ]] && t_str="Socks5($i_type)"
        type_list+=("$t_str")
        target_list+=("端口: $i_port")
      done < "$WARP_INST_FILE"
    fi

    if [ -s "$SOCKS5_INST_FILE" ]; then
      while IFS='|' read -r s_server s_port s_user s_pass s_tag s_status; do
        [ -z "$s_server" ] && continue
        count=$((count + 1))
        socks_list+=("s5_${s_tag}")
        tag_list+=("$s_tag")
        type_list+=("Socks5")
        target_list+=("目标: ${s_server}:${s_port}")
      done < "$SOCKS5_INST_FILE"
    fi

    if [ -s "$SS_INST_FILE" ]; then
      while IFS='|' read -r s_server s_port s_method s_password s_tag s_status; do
        [ -z "$s_server" ] && continue
        count=$((count + 1))
        socks_list+=("ss_${s_tag}")
        tag_list+=("$s_tag")
        type_list+=("Shadowsocks")
        target_list+=("目标: ${s_server}:${s_port}")
      done < "$SS_INST_FILE"
    fi

    if [ -s "$WG_INST_FILE" ]; then
      while IFS='|' read -r w_endpoint w_pvk w_addrs w_pbk w_psk w_res w_tag w_status; do
        [ -z "$w_endpoint" ] && continue
        count=$((count + 1))
        socks_list+=("wg_${w_tag}")
        tag_list+=("$w_tag")
        type_list+=("WireGuard")
        target_list+=("目标: ${w_endpoint}")
      done < "$WG_INST_FILE"
    fi

    if [ -s "$DNS_SNI_INST_FILE" ]; then
      while IFS='|' read -r r_mode r_port r_target r_domains r_tag r_status r_rule_type; do
        [ -z "$r_mode" ] && continue
        count=$((count + 1))
        socks_list+=("dns_${r_tag}")
        tag_list+=("$r_tag")
        local display_type="DNS代理"
        [[ "$r_mode" == "sni" ]] && display_type="SNI反代"
        type_list+=("$display_type")
        target_list+=("目标: $r_target")
      done < "$DNS_SNI_INST_FILE"
    fi

    if [ $count -eq 0 ]; then
      echo
      yellow "当前暂无已启动的出栈代理节点可供测试！"
      sleep 2
      return
    fi

    while true; do
      echo
      echo -e "${blue}==================================================================================${plain}"
      echo -e "${blue}【出栈 IP 及地区检测 (IPv4 / IPv6)】${plain}"
      echo
      for ((i=0; i<count; i++)); do
        local idx=$((i + 1))
        local target_str="${target_list[$i]}"
        local tag_str="Tag: ${tag_list[$i]}"
        [[ ${#target_str} -gt 28 ]] && target_str="${target_str:0:25}..."
        [[ ${#tag_str} -gt 28 ]] && tag_str="${tag_str:0:25}..."
        printf " ${green}[%-2d]${plain}  %-16s  %-28s  %-28s\n" "$idx" "${type_list[$i]}" "$target_str" "$tag_str"
      done
      echo -e "${blue}----------------------------------------------------------------------------------${plain}"
      echo -e " ${yellow}[ A]  检测所有出栈 (全选)${plain}"
      echo -e " ${yellow}[ 0]  返回上层${plain}"
      echo -e "${blue}==================================================================================${plain}"
      readp "请输入要检测的出栈编号 [1-${count}] 或 A (全选)，支持单选/多选(如 1 3 或 1,3 或 1-3)，返回输入 0：" t_choice

      if [ "$t_choice" = "0" ] || [ -z "$t_choice" ]; then
        break
      fi

      local selected_indices=()
      if [[ "$t_choice" =~ ^[Aa]$ ]] || [[ "$t_choice" =~ ^[Aa][Ll][Ll]$ ]]; then
        for ((i=0; i<count; i++)); do
          selected_indices+=("$i")
        done
      else
        local clean_choice=$(echo "$t_choice" | tr ',' ' ')
        for token in $clean_choice; do
          if [[ "$token" =~ ^[0-9]+-[0-9]+$ ]]; then
            local start_idx=$(echo "$token" | cut -d'-' -f1)
            local end_idx=$(echo "$token" | cut -d'-' -f2)
            if [ "$start_idx" -le "$end_idx" ]; then
              for ((k=start_idx; k<=end_idx; k++)); do
                if [ "$k" -ge 1 ] && [ "$k" -le "$count" ]; then
                  selected_indices+=("$((k - 1))")
                fi
              done
            fi
          elif [[ "$token" =~ ^[0-9]+$ ]]; then
            if [ "$token" -ge 1 ] && [ "$token" -le "$count" ]; then
              selected_indices+=("$((token - 1))")
            fi
          fi
        done
      fi

      if [ ${#selected_indices[@]} -eq 0 ]; then
        red "无效的选项！"
        sleep 1
        continue
      fi

      local unique_indices=($(printf "%s\n" "${selected_indices[@]}" | sort -n -u))

      echo
      green "正在对选中的 ${#unique_indices[@]} 个出栈进行 IP 及地区检测..."
      echo

      for i in "${unique_indices[@]}"; do
        local p="${socks_list[$i]}"
        local t="${tag_list[$i]}"
        local typ="${type_list[$i]}"

        echo -e "检测 [${t}] (${typ}) ... "
        if [[ "$p" == "dns_"* ]] || [[ "$p" == "sni_"* ]]; then
          yellow "  ├── [DNS/SNI 代理不支持 IP 检测]"
          yellow "  └── [DNS/SNI 代理不支持 IP 检测]"
        elif [[ "$p" == "s5_"* ]]; then
          test_socks5_ip "$t"
        elif [[ "$p" == "ss_"* ]]; then
          test_ss_ip "$t"
        elif [[ "$p" == "wg_"* ]]; then
          test_wg_custom_ip "$t"
        else
          check_proxy_ip_info "$p"
        fi
        echo
      done

      readp "检测完毕，按回车键继续..." temp_input
    done
  }

  while true; do
    list_warp_instances
    echo -e "${yellow}1 : 添加新的出栈${plain}"
    echo -e "${yellow}2 : 测试出栈连通性 (204响应)${plain}"
    echo -e "${yellow}3 : 出栈 IP 检测 (IPv4/IPv6 & 地区)${plain}"
    echo -e "${yellow}4 : 停止并删除指定编号的出栈${plain}"
    echo -e "${yellow}5 : 停止并清空所有出栈${plain}"
    echo -e "${yellow}0 : 返回主菜单${plain}"
    readp "请选择【0-5】:" m_choice
    case "$m_choice" in
      1)
        return_to_main_flag=0
        add_new_instance
        [[ "$return_to_main_flag" == "1" ]] && break
        ;;
      2) test_outbound_connectivity ;;
      3) test_outbound_ip_menu ;;
      4) remove_instance ;;
      5)
        local confirm_clear=""
        readp "确认要停止并清空所有出栈吗？[y/N] (默认否):" confirm_clear
        if [[ ! "$confirm_clear" =~ ^[Yy]$ ]]; then
          red "已取消删除。"
          sleep 1
          continue
        fi
        while IFS='|' read -r c_port c_type _ <&3; do
          [[ -n "$c_port" ]] && clean_instance_processes "$c_port" "$c_type"
        done 3< "$WARP_INST_FILE"
        remove_health_service
        remove_all_proxy_services
        stop_legacy_proxy
        sed -i 'd' "$WARP_INST_FILE"
        sed -i 'd' "$DNS_SNI_INST_FILE"
        sed -i 'd' "$SS_INST_FILE"
        sed -i 'd' "$WG_INST_FILE"
        sed -i 'd' "$SOCKS5_INST_FILE"
        rm -f "$SBFOLDER"/usque_*.json
        rm -rf "$SBFOLDER"/warp_inst_*
        rebuild_singbox_outbounds
        restartsb
        green "已停止并清除所有出站与分流规则！"
        sleep 2
        break
        ;;
      0) break ;;
      *) break ;;
    esac
  done
  sb
}

# --- CDN configuration ---
vmesscfadd() {
  echo
  green "推荐使用稳定的世界大厂或组织的官方 CDN 域名作为 CDN 优选地址："
  blue "cloudflare-ech.com"
  blue "www.visa.com.sg"
  blue "www.wto.org"
  blue "www.web.com"
  echo
  yellow "1: 自定义 VMess-WS(TLS) 主协议节点的 CDN 优选地址"
  yellow "2: 针对选项 1，重置客户端 host/sni 域名 (IP 解析到 CF 上的域名)"
  yellow "3: 自定义 VMess-WS(TLS)-Argo 节点的 CDN 优选地址"
  yellow "0: 返回上层"
  readp "请选择【0-3】:" menu
  if [ "$menu" = "1" ]; then
    echo
    green "请确保 VPS 的 IP 已解析到 Cloudflare 的域名上"
    if [[ ! -f "$SBFOLDER/cfymjx.txt" ]] 2>/dev/null; then
      readp "输入客户端 host/sni 域名 (IP 解析到 CF 上的域名):" menu
      echo "$menu" > "$SBFOLDER/cfymjx.txt"
    fi
    echo
    readp "输入自定义的优选 IP/域名:" menu
    echo "$menu" > "$SBFOLDER/cfvmadd_local.txt"
    sbshare > /dev/null 2>&1
    green "设置成功，选择主菜单 9 进行节点配置更新" && sleep 2 && vmesscfadd
  elif [ "$menu" = "2" ]; then
    rm -rf "$SBFOLDER/cfymjx.txt"
    sbshare > /dev/null 2>&1
    green "重置成功，可选择 1 重新设置" && sleep 2 && vmesscfadd
  elif [ "$menu" = "3" ]; then
    readp "输入自定义的优选 IP/域名:" menu
    echo "$menu" > "$SBFOLDER/cfvmadd_argo.txt"
    sbshare > /dev/null 2>&1
    green "设置成功，选择主菜单 9 进行节点配置更新" && sleep 2 && vmesscfadd
  else
    changeserv
  fi
}

# --- Core Updates / Switching ---
lapre() {
  json=$(curl -Ls --max-time 3 https://data.jsdelivr.com/v1/package/gh/SagerNet/sing-box)
  if echo "$json" | grep -q '"versions"'; then
    latcore=$(echo "$json" | grep -Eo '"[0-9.]+",' | head -n1 | tr -d '",')
    precore=$(echo "$json" | grep -Eo '"[0-9.]*-[^"]*"' | head -n1 | tr -d '",')
  else
    page=$(curl -Ls --max-time 3 https://github.com/SagerNet/sing-box/releases)
    latcore=$(echo "$page" | grep -oE 'tag/v[0-9.]+' | head -n1 | cut -d'v' -f2)
    precore=$(echo "$page" | grep -oE '/tag/v[0-9.]+-[^"]+' | head -n1 | cut -d'v' -f2)
  fi
  inscore=$("$SBFOLDER/sing-box" version 2>/dev/null | awk '/version/{print $NF}')
  sbnh=$(echo "$inscore" | cut -d '.' -f 1,2)
}

upsbcroe() {
  sbactive
  lapre
  [[ $inscore =~ ^[0-9.]+$ ]] && lat="【已安装v$inscore】" || pre="【已安装v$inscore】"
  green "1: 升级/切换 Sing-box 最新正式版 v$latcore  ${bblue}${lat}${plain}"
  green "2: 升级/切换 Sing-box 最新测试版 v$precore  ${bblue}${pre}${plain}"
  green "3: 切换 Sing-box 某个正式版或测试版，需指定版本号 (建议 1.11.0 及以上版本)"
  local caddy_cur=""
  if [[ -f /usr/local/bin/caddy ]]; then
    caddy_cur=$(installed_caddy_version)
    green "4: 更新 Caddy 到 v$CADDY_VERSION  ${bblue}【已安装v$caddy_cur】${plain}"
  fi
  green "0: 返回上层"
  readp "请选择【0-$([[ -n "$caddy_cur" ]] && echo 4 || echo 3)】:" menu
  if [[ "$menu" = "4" && -n "$caddy_cur" ]]; then
    update_caddy
    sleep 3 && sb
    return
  fi
  if [ "$menu" = "1" ]; then
    upcore=$(curl -Ls https://github.com/SagerNet/sing-box/releases/latest | grep -oP 'tag/v\K[0-9.]+' | head -n 1)
  elif [ "$menu" = "2" ]; then
    upcore=$(curl -Ls https://github.com/SagerNet/sing-box/releases | grep -oP '/tag/v\K[0-9.]+-[^"]+' | head -n 1)
  elif [ "$menu" = "3" ]; then
    echo
    red "注意: 版本号在 https://github.com/SagerNet/sing-box/tags 可查，且有Downloads字样 (建议1.11.0及以上版本)"
    green "正式版版本号格式：数字.数字.数字 (例：1.11.0)"
    green "测试版版本号格式：数字.数字.数字-alpha或rc或beta.数字 (例：1.13.0-alpha.1)"
    readp "请输入Sing-box版本号：" upcore
  else
    sb
  fi
  
  if [[ -n $upcore ]]; then
    green "开始下载并更新Sing-box内核……请稍等"
    sbname="sing-box-$upcore-linux-$cpu"
    curl -L -o "$SBFOLDER/sing-box.tar.gz" -# --retry 2 "https://github.com/SagerNet/sing-box/releases/download/v$upcore/$sbname.tar.gz"
    if [[ -f "$SBFOLDER/sing-box.tar.gz" ]]; then
      tar xzf "$SBFOLDER/sing-box.tar.gz" -C "$SBFOLDER"
      mv "$SBFOLDER/$sbname/sing-box" "$SBFOLDER/sing-box"
      rm -rf "$SBFOLDER/sing-box.tar.gz" "$SBFOLDER/$sbname"
      if [[ -f "$SBFOLDER/sing-box" ]]; then
        chown root:root "$SBFOLDER/sing-box"
        chmod +x "$SBFOLDER/sing-box"
        sbnh=$("$SBFOLDER/sing-box" version 2>/dev/null | awk '/version/{print $NF}' 2>/dev/null | cut -d '.' -f 1,2)
        restartsb && sbshare > /dev/null 2>&1
        blue "成功升级/切换 Sing-box 内核版本：$("$SBFOLDER/sing-box" version | awk '/version/{print $NF}')" && sleep 3 && sb
      else
        red "下载 Sing-box 内核不完整，安装失败，请重试" && upsbcroe
      fi
    else
      red "下载 Sing-box 内核失败或不存在，请重试" && upsbcroe
    fi
  else
    red "版本号检测出错，请重试" && upsbcroe
  fi
}

# --- Service Autostart / Cron / Shortcut hooks ---
cronsb() {
  uncronsb
  crontab -l 2>/dev/null > /tmp/crontab.tmp
  echo "0 1 * * * systemctl restart sing-box;rc-service sing-box restart" >> /tmp/crontab.tmp
  crontab /tmp/crontab.tmp >/dev/null 2>&1
  rm /tmp/crontab.tmp
}

uncronsb() {
  crontab -l 2>/dev/null > /tmp/crontab.tmp
  sed -i '/sing-box/d' /tmp/crontab.tmp
  sed -i '/sbwpph/d' /tmp/crontab.tmp
  sed -i '/warp-plus/d' /tmp/crontab.tmp
  sed -i '/url http/d' /tmp/crontab.tmp
  sed -i '/websbox/d' /tmp/crontab.tmp
  crontab /tmp/crontab.tmp >/dev/null 2>&1
  rm /tmp/crontab.tmp
}

# 下载指定版本的正式脚本：优先 Release 附件，其次同名 tag 的源码（需补写版本号）
download_release_script() {
  local ver="$1" out="$2" url
  [[ -z "$ver" || "$ver" == "null" || "$ver" == "DuolaD_DEV" ]] && return 1
  for url in \
    "https://github.com/DuolaD/Sing-Box-DuolaD/releases/download/${ver}/sb.sh" \
    "https://raw.githubusercontent.com/DuolaD/Sing-Box-DuolaD/${ver}/sb.sh"; do
    rm -f "$out"
    if curl -fsSL --retry 2 "$url" -o "$out" 2>/dev/null && grep -q "sing-box" "$out" 2>/dev/null; then
      sed -i "s/^SCRIPT_VERSION=\".*\"/SCRIPT_VERSION=\"${ver}\"/" "$out" && return 0
    fi
  done
  rm -f "$out"
  return 1
}

lnsb() {
  if [[ -f "$0" && -s "$0" && "$0" != /dev/fd/* && "$0" != /proc/* && "$0" != "bash" && "$0" != "-bash" && "$0" != "sh" && "$0" != "-sh" ]]; then
    if [[ ! "$0" -ef "$SCRIPT_SHORTCUT" ]]; then
      rm -rf "$SCRIPT_SHORTCUT"
      cp -f "$0" "$SCRIPT_SHORTCUT" 2>/dev/null
    fi
  else
    # 快捷命令与当前运行的脚本保持同一版本：开发版取 main，正式版取对应 Release
    local tmp_sc="/tmp/sb_sc.sh"
    rm -f "$tmp_sc"
    if [[ "$SCRIPT_VERSION" == "DuolaD_DEV" ]]; then
      curl -fsSL --retry 2 "$SCRIPT_URL" -o "$tmp_sc" 2>/dev/null || \
      wget -qO "$tmp_sc" "$SCRIPT_URL" 2>/dev/null
    else
      download_release_script "$SCRIPT_VERSION" "$tmp_sc"
    fi
    if [[ -s "$tmp_sc" ]] && grep -q "sing-box" "$tmp_sc" 2>/dev/null; then
      rm -rf "$SCRIPT_SHORTCUT"
      cp -f "$tmp_sc" "$SCRIPT_SHORTCUT" 2>/dev/null
    else
      red "快捷命令 sb 的脚本下载失败，请检查网络后重新运行安装命令"
    fi
    rm -f "$tmp_sc"
  fi
  chmod +x "$SCRIPT_SHORTCUT" 2>/dev/null
}

get_script_release_info() {
  local api_res
  api_res=$(curl -Ls --max-time 5 https://api.github.com/repos/DuolaD/Sing-Box-DuolaD/releases/latest 2>/dev/null)
  if echo "$api_res" | grep -q '"tag_name"'; then
    latestV=$(echo "$api_res" | jq -r '.tag_name' 2>/dev/null)
    [[ "$latestV" == "null" || -z "$latestV" ]] && latestV=$(echo "$api_res" | grep -oP '"tag_name":\s*"\K[^"]+')
    release_body=$(echo "$api_res" | jq -r '.body' 2>/dev/null)
    [[ "$release_body" == "null" || -z "$release_body" ]] && release_body=$(echo "$api_res" | grep -oP '"body":\s*"\K[^"]+' | sed 's/\\r\\n/\n/g; s/\\n/\n/g')
  else
    latestV=$(curl -Ls --max-time 5 https://github.com/DuolaD/Sing-Box-DuolaD/releases/latest | grep -oP 'tag/\K[^"]+' | head -n 1)
    if [[ -n "$latestV" ]]; then
      release_body="请访问 https://github.com/DuolaD/Sing-Box-DuolaD/releases/tag/${latestV} 查看更新日志。"
    fi
  fi
  [[ -z "$latestV" ]] && latestV="$SCRIPT_VERSION"
}

upscript() {
  if [[ ! -f "$SCRIPT_SHORTCUT" ]]; then
    red "未正常安装Sing-box" && exit
  fi
  green "开始检测并下载 Sing-box 最新脚本……"
  get_script_release_info
  if [[ -z "$latestV" ]]; then
    red "无法获取最新版本信息，更新失败！" && sleep 3 && sb
    return 1
  fi

  local tmp_script="/tmp/sb_new.sh"
  if download_release_script "$latestV" "$tmp_script"; then
    cp -f "$tmp_script" "$0" 2>/dev/null
    cp -f "$tmp_script" "$SCRIPT_SHORTCUT" 2>/dev/null
    chmod +x "$SCRIPT_SHORTCUT" "$0" 2>/dev/null
    echo "$latestV" > "$SBFOLDER/v"
    rm -f "$tmp_script"
    green "Sing-box 安装脚本成功升级至：$latestV" && sleep 3 && exec bash "$SCRIPT_SHORTCUT"
  else
    rm -f "$tmp_script"
    red "新脚本下载失败或无效，已保留当前脚本，请稍后再试！" && sleep 3 && sb
  fi
}

# --- Uninstall logic ---
unins() {
  readp "是否确认卸载 Sing-box？\n1: 是，确认卸载\n2: 否，取消返回\n请选择【1-2】:" choose
  if [[ "$choose" != "1" ]]; then
    red "已取消卸载！"
    sb
    return 1
  fi
  if command -v apk >/dev/null 2>&1; then
    for svc in sing-box argo usque gost caddy; do
      rc-service "$svc" stop >/dev/null 2>&1
      rc-update del "$svc" default >/dev/null 2>&1
    done
    rm -rf /etc/init.d/{sing-box,argo,usque,gost,caddy}
  else
    for svc in sing-box argo usque gost caddy; do
      systemctl stop "$svc" >/dev/null 2>&1
      systemctl disable "$svc" >/dev/null 2>&1
    done
    rm -rf /etc/systemd/system/{sing-box.service,argo.service,usque.service,gost.service,caddy.service}
    systemctl daemon-reload >/dev/null 2>&1
  fi
  rm -f /usr/local/bin/usque /usr/local/bin/gost /usr/local/bin/caddy
  
  if [[ -d ~/.acme.sh ]]; then
    ~/.acme.sh/acme.sh --uninstall >/dev/null 2>&1
    rm -rf ~/.acme.sh >/dev/null 2>&1
  fi
  
  local clean_json=$(strip_json_comments "$SBFOLDER/sb.json" 2>/dev/null)
  local vm_listen_port=$(echo "$clean_json" | jq -r ' (.inbounds[] | select(.tag == "vmess-ws-sb") | .listen_port) // empty' 2>/dev/null)
  [ -n "$vm_listen_port" ] && ps -ef | grep "[l]ocalhost:$vm_listen_port" | awk '{print $2}' | xargs kill 2>/dev/null
  remove_argo_temp
  remove_health_service
  remove_all_proxy_services
  ps -ef | grep -E '[s]bwpph|[w]arp-plus|[g]ost|[u]sque|[c]loudflared|[c]addy' | awk '{print $2}' | xargs kill -9 2>/dev/null
  uninstall_warp_cli
  kill -15 $(pgrep -f 'websbox' 2>/dev/null) >/dev/null 2>&1

  # Clean up iptables redirect rules for usque-user
  local uu_uid=$(id -u usque-user 2>/dev/null)
  local grep_pattern="usque-user"
  if [[ -n $uu_uid ]]; then
    grep_pattern="usque-user|$uu_uid"
  fi
  iptables-save 2>/dev/null | grep -E "$grep_pattern" | sed 's/^-A //g' | while read -r line; do
    iptables -t nat -D $line >/dev/null 2>&1
    iptables -t filter -D $line >/dev/null 2>&1
    iptables -D $line >/dev/null 2>&1
  done
  ip6tables-save 2>/dev/null | grep -E "$grep_pattern" | sed 's/^-A //g' | while read -r line; do
    ip6tables -t nat -D $line >/dev/null 2>&1
    ip6tables -t filter -D $line >/dev/null 2>&1
    ip6tables -D $line >/dev/null 2>&1
  done

  # Clean up user
  if id -u usque-user >/dev/null 2>&1; then
    userdel usque-user >/dev/null 2>&1
  fi

  rm -f /etc/sysctl.d/99-gost-usque.conf
  sysctl --system >/dev/null 2>&1
  
  rm -rf "$SBFOLDER" /var/Sing-Box-DuolaD sb_update "$SCRIPT_SHORTCUT" /root/geoip.db /root/geosite.db /root/warpapi /root/warpip /root/websbox /root/tcpx.sh
  rm -f /etc/local.d/alpineargo.start /etc/local.d/alpinesub.start /etc/local.d/alpinews5.start /etc/local.d/alpinecaddy.start
  uncronsb
  iptables -t nat -F PREROUTING >/dev/null 2>&1
  netfilter-persistent save >/dev/null 2>&1
  service iptables save >/dev/null 2>&1
  green "Sing-box卸载完成！"
  blue "欢迎继续使用Sing-box安装脚本：sb"
  echo
}

# --- Auxiliary System Status Check & Menus ---
sbactive() {
  if [[ ! -f "$SBFOLDER/sb.json" ]]; then
    red "未正常启动Sing-box，请卸载重装或者选择10查看运行日志反馈" && exit
  fi
}

sbsm() {
  echo
  green "Sing-Box 五协议共存一键安装管理脚本"
  blue "支持协议：VLESS-Reality-Vision、VMess-WS(TLS)+Argo、Hysteria2、TUIC、AnyTLS"
  blue "脚本特色：集成多协议，支持 Acme 证书自动申请，提供双栈分流支持以及 WARP 代理支持"
  echo
}

# 持续显示日志，按 Ctrl+C 只结束日志、不退出脚本
follow_log() {
  red "退出日志 Ctrl+c"
  trap ':' INT
  "$@"
  trap - INT
  echo
}

# Alpine：显示 syslog 中某个服务的日志，没有记录时返回 1
follow_syslog() {
  local log=/var/log/messages lines
  lines=$(cat "$log.0" "$log" 2>/dev/null | grep -a " $1: " | tail -n 50)
  [ -n "$lines" ] || return 1
  echo "$lines"
  follow_log syslog_tail "$log" "$1"
}

syslog_tail() { tail -n 0 -F "$1" 2>/dev/null | grep -a --line-buffered " $2: "; }

show_log() {
  local kind="$1" port="$2"
  case "$kind" in
    singbox)
      if command -v apk >/dev/null 2>&1; then
        if ! follow_syslog sing-box; then
          yellow "系统日志里没有 Sing-box 的记录，以下是配置检查结果："
          "$SBFOLDER/sing-box" check -c "$SBFOLDER/config.json" -C "$SBFOLDER/conf/" && green "配置正常"
        fi
      else
        follow_log journalctl -u sing-box.service -o cat -n 50 -f
      fi
      ;;
    proxy)
      if [ -f "/etc/init.d/sb-proxy-$port" ]; then
        follow_log tail -n 50 -F "$SBFOLDER/warp_inst_${port}/run.log"
      else
        follow_log journalctl -u "sb-proxy-$port" --no-hostname -n 50 -f
      fi
      ;;
    warpcli) follow_log journalctl -u warp-svc --no-hostname -n 50 -f ;;
    health)
      if [ -s "$HEALTH_LOG" ]; then
        follow_log tail -n 50 -F "$HEALTH_LOG"
      else
        green "目前没有异常或重连记录"
      fi
      ;;
    argotemp)
      if [ -f /etc/systemd/system/argo-temp.service ]; then
        yellow "服务记录 (重启、换域名)："
        journalctl -u argo-temp --no-hostname -n 10 --no-pager
        yellow "隧道日志："
      fi
      follow_log tail -n 50 -F "$SBFOLDER/argo.log"
      ;;
    argo)
      if [ -f /etc/init.d/argo ]; then
        follow_syslog argo || yellow "系统日志里没有 Argo 固定隧道的记录"
      else
        follow_log journalctl -u argo --no-hostname -n 50 -f
      fi
      ;;
  esac
}

sblog() {
  local kinds ports names port type country tag rest i choice
  while true; do
    kinds=(singbox) ports=("") names=("Sing-box")
    while IFS='|' read -r port type country tag rest; do
      [ -z "$port" ] && continue
      if [ "$type" = "warp-cli" ]; then
        kinds+=(warpcli)
      elif proxy_service_exists "$port"; then
        kinds+=(proxy)
      else
        continue
      fi
      get_proxy_state "$port" "$type"
      ports+=("$port")
      names+=("$type (端口 $port，$tag)  $PROXY_STATE")
    done < <(cat "$WARP_INST_FILE" 2>/dev/null)
    if [ ${#kinds[@]} -gt 1 ] || [ -f "$WARP_HEALTH_CONF" ]; then
      kinds+=(health); ports+=(""); names+=("本地代理与内置 WARP 出口的断线与重连记录")
    fi
    if argo_temp_installed; then
      kinds+=(argotemp); ports+=(""); names+=("Argo 临时隧道")
    fi
    if [ -f /etc/systemd/system/argo.service ] || [ -f /etc/init.d/argo ]; then
      kinds+=(argo); ports+=(""); names+=("Argo 固定隧道")
    fi

    echo
    green "请选择要查看的日志："
    for i in "${!kinds[@]}"; do
      echo -e "${yellow}$((i + 1)): ${names[i]}${plain}"
    done
    yellow "0: 返回主菜单"
    readp "请选择【0-${#kinds[@]}】(回车默认 1):" choice || return
    choice=${choice:-1}
    if [ "$choice" = 0 ]; then
      sb
      return
    fi
    if [[ ! "$choice" =~ ^[1-9][0-9]?$ ]] || [ "$choice" -gt ${#kinds[@]} ]; then
      red "输入错误，请重新选择"
      continue
    fi
    show_log "${kinds[choice-1]}" "${ports[choice-1]}"
  done
}


cfwarp() {
  if ! command -v wget &>/dev/null; then
    if command -v apt &>/dev/null; then
      apt update -y && apt install -y wget
    elif command -v yum &>/dev/null; then
      yum install -y wget
    elif command -v dnf &>/dev/null; then
      dnf install -y wget
    elif command -v apk &>/dev/null; then
      apk add wget
    fi
  fi
  wget -N https://gitlab.com/fscarmen/warp/-/raw/main/menu.sh ; bash menu.sh [option] [lisence/url/token]
}

bbr() {
  if [ -f "/etc/alpine-release" ]; then
    while true; do
      clear
      local congestion_algorithm=$(sysctl -n net.ipv4.tcp_congestion_control)
      local queue_algorithm=$(sysctl -n net.core.default_qdisc)
      echo "当前TCP阻塞算法: $congestion_algorithm $queue_algorithm"

      echo ""
      echo "BBR管理"
      echo "------------------------"
      echo "1. 开启BBRv3              2. 关闭BBRv3（会重启）"
      echo "------------------------"
      echo "0. 返回上一级选单"
      echo "------------------------"
      readp "请输入你的选择: " sub_choice

      case $sub_choice in
        1)
          local CONF="/etc/sysctl.d/99-kejilion-bbr.conf"
          mkdir -p /etc/sysctl.d
          echo "net.core.default_qdisc=fq" > "$CONF"
          echo "net.ipv4.tcp_congestion_control=bbr" >> "$CONF"

          sed -i '/net.ipv4.tcp_congestion_control/d' /etc/sysctl.conf 2>/dev/null
          sed -i '/net.core.default_qdisc/d' /etc/sysctl.conf 2>/dev/null

          sysctl -p "$CONF" >/dev/null 2>&1 || sysctl --system >/dev/null 2>&1
          ;;
        2)
          sed -i '/net.ipv4.tcp_congestion_control=/d' /etc/sysctl.conf
          sysctl -p
          readp "现在重启服务器吗？(Y/N): " rboot
          case "$rboot" in
            [Yy])
              echo "已重启"
              reboot
              ;;
            *)
              echo "已取消"
              ;;
          esac
          ;;
        *)
          break
          ;;
      esac
    done
  else
    if ! command -v wget &>/dev/null; then
      if command -v apt &>/dev/null; then
        apt update -y && apt install -y wget
      elif command -v yum &>/dev/null; then
        yum install -y wget
      elif command -v dnf &>/dev/null; then
        dnf install -y wget
      elif command -v apk &>/dev/null; then
        apk add wget
      fi
    fi
    wget --no-check-certificate -O tcpx.sh https://raw.githubusercontent.com/ylx2016/Linux-NetSpeed/master/tcpx.sh
    chmod +x tcpx.sh
    ./tcpx.sh
  fi
}

# --- 系统工具与依赖抽象 ---
has_cmd() { command -v "$1" >/dev/null 2>&1; }

detect_pkg_manager() {
  if has_cmd apt-get; then echo "apt"
  elif has_cmd dnf;    then echo "dnf"
  elif has_cmd yum;    then echo "yum"
  elif has_cmd apk;    then echo "apk"
  else                     echo "unknown"
  fi
}

detect_init_system() {
  if has_cmd systemctl && systemctl --version >/dev/null 2>&1; then echo "systemd"
  elif has_cmd rc-service; then echo "openrc"
  else                          echo "unknown"
  fi
}

pkg_installed() {
  local pkg="$1"
  local pm="${PKG_MANAGER:-$(detect_pkg_manager)}"
  case "$pm" in
    apt) [ "$(dpkg-query -W -f='${db:Status-Status}' "$pkg" 2>/dev/null || true)" = "installed" ] ;;
    apk) apk info -e "$pkg" >/dev/null 2>&1 ;;
    yum|dnf) rpm -q "$pkg" >/dev/null 2>&1 ;;
    *)   return 1 ;;
  esac
}

pkg_update_once() {
  local stamp="/tmp/.sb_pkg_updated"
  [ -f "$stamp" ] && return 0
  local pm="${PKG_MANAGER:-$(detect_pkg_manager)}"
  case "$pm" in
    apt) apt-get update -y >/dev/null 2>&1 ;;
    apk) apk update -q >/dev/null 2>&1 ;;
    yum) yum makecache -y >/dev/null 2>&1 ;;
    dnf) dnf makecache -y >/dev/null 2>&1 ;;
  esac
  touch "$stamp"
}

install_pkg() {
  local pkg="$1"
  pkg_installed "$pkg" && return 0
  pkg_update_once
  local pm="${PKG_MANAGER:-$(detect_pkg_manager)}"
  case "$pm" in
    apt) apt-get install -y "$pkg" >/dev/null 2>&1 || { red "依赖安装失败：$pkg"; return 1; } ;;
    apk) apk add -q "$pkg" >/dev/null 2>&1 || { red "依赖安装失败：$pkg"; return 1; } ;;
    yum) yum install -y "$pkg" >/dev/null 2>&1 || { red "依赖安装失败：$pkg"; return 1; } ;;
    dnf) dnf install -y "$pkg" >/dev/null 2>&1 || { red "依赖安装失败：$pkg"; return 1; } ;;
    *)   red "不支持的包管理器，请手动安装: $pkg"; return 1 ;;
  esac
}

openrc_service_exists() {
  local service="$1"
  [ -e "/etc/init.d/$service" ] || rc-service -e "$service" >/dev/null 2>&1
}

openrc_service_enabled() {
  local service="$1" runlevel="${2:-default}"
  rc-update show "$runlevel" 2>/dev/null | awk -v svc="$service" '$1 == svc {found=1} END {exit !found}'
}

openrc_enable_service() {
  local service="$1" runlevel="${2:-default}"
  openrc_service_enabled "$service" "$runlevel" && return 0
  rc-update add "$service" "$runlevel"
}

openrc_disable_service() {
  local service="$1" runlevel="${2:-default}"
  openrc_service_enabled "$service" "$runlevel" || return 0
  rc-update del "$service" "$runlevel"
}

openrc_service_running() {
  local service="$1"
  rc-service "$service" status >/dev/null 2>&1
}

openrc_start_service() {
  local service="$1"
  openrc_service_running "$service" && return 0
  rc-service "$service" start
}

openrc_stop_service() {
  local service="$1"
  openrc_service_running "$service" || return 0
  rc-service "$service" stop
}

run_with_timeout() {
  local seconds="$1"
  shift
  if has_cmd timeout; then
    timeout "$seconds" "$@"
  else
    "$@"
  fi
}

# --- Chrony 系统时间同步控制套件 ---
chrony_service_name() {
  local init_sys="${INIT_SYSTEM:-$(detect_init_system)}"
  case "$init_sys" in
    systemd)
      if systemctl cat chrony >/dev/null 2>&1; then
        echo "chrony"
      elif systemctl cat chronyd >/dev/null 2>&1; then
        echo "chronyd"
      else
        echo "chrony"
      fi
      ;;
    openrc)
      if openrc_service_exists chronyd; then
        echo "chronyd"
      elif openrc_service_exists chrony; then
        echo "chrony"
      fi
      ;;
  esac
}

chrony_service_running() {
  local service="$1"
  local init_sys="${INIT_SYSTEM:-$(detect_init_system)}"
  case "$init_sys" in
    systemd) systemctl is-active --quiet "$service" 2>/dev/null ;;
    openrc)  openrc_service_running "$service" ;;
    *)       return 1 ;;
  esac
}

chrony_service_start() {
  local service="$1"
  local init_sys="${INIT_SYSTEM:-$(detect_init_system)}"
  case "$init_sys" in
    systemd)
      systemctl reset-failed "$service" >/dev/null 2>&1 || true
      systemctl start "$service"
      ;;
    openrc)
      openrc_start_service "$service"
      ;;
    *) return 1 ;;
  esac
}

chrony_service_enable() {
  local service="$1"
  local init_sys="${INIT_SYSTEM:-$(detect_init_system)}"
  case "$init_sys" in
    systemd) systemctl enable "$service" >/dev/null 2>&1 || true ;;
    openrc)  openrc_enable_service "$service" default >/dev/null 2>&1 || true ;;
  esac
}

chrony_timeout() {
  run_with_timeout "$@"
}

chronyc_tracking_ready() {
  chrony_timeout 3 chronyc tracking >/dev/null 2>&1
}

chrony_service_status() {
  local service="$1"
  if chrony_service_running "$service"; then
    green "chrony: 运行中"
  else
    yellow "chrony: 未运行"
  fi
}

chrony_prepare_for_service_control() {
  local service="$1"
  local init_sys="${INIT_SYSTEM:-$(detect_init_system)}"
  if [ "$init_sys" = "systemd" ]; then
    systemctl stop systemd-timesyncd >/dev/null 2>&1 || true
    systemctl disable systemd-timesyncd >/dev/null 2>&1 || true
    systemctl reset-failed "$service" >/dev/null 2>&1 || true
  fi
}

chrony_repair_service() {
  local service="$1"
  local init_sys="${INIT_SYSTEM:-$(detect_init_system)}"
  chrony_prepare_for_service_control "$service"
  if chrony_service_start "$service" >/dev/null 2>&1; then
    sleep 1
    chrony_service_running "$service"
    return
  fi

  case "$init_sys" in
    systemd) systemctl stop "$service" >/dev/null 2>&1 || true ;;
    openrc)  openrc_stop_service "$service" >/dev/null 2>&1 || true ;;
  esac
  pkill -9 chronyd >/dev/null 2>&1 || true
  rm -f /run/chrony/chronyd.pid >/dev/null 2>&1 || true
  chrony_service_start "$service" >/dev/null 2>&1 || return 1
  sleep 1
  chrony_service_running "$service"
}

sync_system_time_chrony() {
  clear
  red "--- 一键同步系统时间 ---"
  if ! has_cmd chronyc; then
    yellow "未检测到 chrony，开始安装..."
    install_pkg chrony || { red "chrony 安装失败。"; readp "按回车键继续..." unused; return 1; }
    local installed_service
    installed_service="$(chrony_service_name)"
    [ -n "$installed_service" ] && chrony_service_enable "$installed_service"
  fi
  has_cmd chronyc || { red "chrony 安装后仍未找到 chronyc，无法继续校时。"; readp "按回车键继续..." unused; return 1; }

  local chrony_service
  chrony_service="$(chrony_service_name)"
  if [ -z "$chrony_service" ]; then
    red "chrony 已安装，但未找到可用服务（OpenRC 通常应为 chronyd）。"
    yellow "当前可能是 Alpine/LXC 精简环境，缺少 chrony 的 OpenRC 服务脚本。"
    yellow "如果这是 LXC 容器，请在宿主机校准时间，容器会跟随宿主机时间。"
    readp "按回车键继续..." unused
    return 1
  fi

  if ! chrony_service_running "$chrony_service" || ! chronyc_tracking_ready; then
    yellow "开始修复 chrony 服务状态..."
    if ! chrony_repair_service "$chrony_service"; then
      red "chrony 服务未能启动：${chrony_service}"
      yellow "当前环境可能不允许容器主动校时，请在宿主机校准时间。"
      chrony_service_status "$chrony_service"
      readp "按回车键继续..." unused
      return 1
    fi
    chrony_service_enable "$chrony_service"
  fi

  if ! chronyc_tracking_ready; then
    red "chrony 服务已启动，但无法读取同步状态。"
    yellow "当前环境可能不允许容器主动校时，请在宿主机校准时间。"
    chrony_service_status "$chrony_service"
    readp "按回车键继续..." unused
    return 1
  fi

  local step_out
  if step_out="$(chrony_timeout 5 chronyc -a makestep 2>&1)"; then
    green "时间同步完成。"
  else
    yellow "当前环境可能不允许容器主动校时，请在宿主机校准时间。"
    [ -n "$step_out" ] && echo "$step_out"
  fi
  chrony_service_status "$chrony_service"
  readp "按回车键继续..." unused
}

# --- 二级菜单：更改系统设置 ---
system_settings() {
  while true; do
    clear
    white "================================================================================"
    green "                           更改系统设置                                 "
    white "================================================================================"
    local service chrony_st cur_time
    service="$(chrony_service_name)"
    if [ -n "$service" ] && chrony_service_running "$service"; then
      chrony_st="${green}运行中${plain}"
    else
      chrony_st="${yellow}未运行${plain}"
    fi
    cur_time="$(date '+%Y-%m-%d %H:%M:%S %Z')"
    echo -e "当前系统时间：$blue$cur_time$plain"
    echo -e "时间同步服务：$blue${service:-chrony}$plain ($chrony_st)"
    white "--------------------------------------------------------------------------------"
    green " 1. 一键校准系统时间"
    green " 2. 更改 BBR 设置"
    white "--------------------------------------------------------------------------------"
    green " 0. 返回主菜单"
    white "================================================================================"
    echo
    readp "请输入数字【0-2】:" sub_choice
    case "$sub_choice" in
      1) sync_system_time_chrony ;;
      2) bbr ;;
      0|"") sb; break ;;
      *) yellow "无效选项，请重新选择" ; sleep 1 ;;
    esac
  done
}

showprotocol() {
  load_display_settings
  if [[ "$SHOW_OUTBOUND_INFO" != "1" && "$SHOW_PROTO_INFO" != "1" && "$SHOW_ROUTE_INFO" != "1" ]]; then
    return
  fi

  if [[ "$SHOW_PROTO_INFO" == "1" || "$SHOW_ROUTE_INFO" == "1" ]]; then
    result_vl_vm_hy_tu
    allports
    sbymfl
  fi
  local clean_json=$(strip_json_comments "$SBFOLDER/sb.json")

  # --- Section 3: Outbound Info ---
  if [[ "$SHOW_OUTBOUND_INFO" == "1" ]]; then
    init_warp_instances_db
    local has_socks=0
    local has_socks5=0
    local has_ss=0
    local has_wg=0
    local has_dns_sni=0
    [[ -s "$WARP_INST_FILE" ]] && has_socks=1
    [[ -s "$SOCKS5_INST_FILE" ]] && has_socks5=1
    [[ -s "$SS_INST_FILE" ]] && has_ss=1
    [[ -s "$WG_INST_FILE" ]] && has_wg=1
    [[ -s "$DNS_SNI_INST_FILE" ]] && has_dns_sni=1

    if [[ $has_socks -eq 0 && $has_socks5 -eq 0 && $has_ss -eq 0 && $has_wg -eq 0 && $has_dns_sni -eq 0 ]]; then
      echo -e "已出站通道状态：${yellow}未启动/无代理实例${plain}"
      if [[ "$SHOW_PROTO_INFO" == "1" || "$SHOW_ROUTE_INFO" == "1" ]]; then
        echo -e "${blue}----------------------------------------------------------------------------------${plain}"
      fi
    else
      local total_count=0
      [[ $has_socks -eq 1 ]] && total_count=$((total_count + $(grep -c '|' "$WARP_INST_FILE")))
      [[ $has_socks5 -eq 1 ]] && total_count=$((total_count + $(grep -c '|' "$SOCKS5_INST_FILE")))
      [[ $has_ss -eq 1 ]] && total_count=$((total_count + $(grep -c '|' "$SS_INST_FILE")))
      [[ $has_wg -eq 1 ]] && total_count=$((total_count + $(grep -c '|' "$WG_INST_FILE")))
      [[ $has_dns_sni -eq 1 ]] && total_count=$((total_count + $(grep -c '|' "$DNS_SNI_INST_FILE")))
      local bad_count=0 b_port b_type
      while IFS='|' read -r b_port b_type _; do
        [[ -z "$b_port" ]] && continue
        get_proxy_state "$b_port" "$b_type"
        bad_count=$((bad_count + PROXY_BAD))
      done < "$WARP_INST_FILE"
      if [[ $bad_count -gt 0 ]]; then
        echo -e "已出站通道状态：${red}${bad_count} 个异常${plain} (共 ${total_count} 个出站通道，详情见主菜单 13)"
      else
        echo -e "已出站通道状态：${green}已启动${plain} (共 ${total_count} 个出站通道)"
      fi
      echo -e "${blue}----------------------------------------------------------------------------------${plain}"
      local count=1

      if [[ $has_socks -eq 1 ]]; then
        while IFS='|' read -r i_port i_type i_country i_tag i_status; do
          [[ -z "$i_port" ]] && continue
          local type_str="Socks5"
          [[ "$i_type" != "NONE" && -n "$i_type" ]] && type_str="Socks5($i_type)"
          local target_str="端口: $i_port"
          local tag_str="Tag: $i_tag"
          [[ ${#target_str} -gt 28 ]] && target_str="${target_str:0:25}..."
          [[ ${#tag_str} -gt 28 ]] && tag_str="${tag_str:0:25}..."
          get_proxy_state "$i_port" "$i_type"
          printf " ${green}[%-2d]${plain}  %-16s  %-28s  %-28s  %b\n" \
            "$count" "$type_str" "$target_str" "$tag_str" "$PROXY_STATE"
          ((count++))
        done < "$WARP_INST_FILE"
      fi

      if [[ $has_socks5 -eq 1 ]]; then
        while IFS='|' read -r s_server s_port s_user s_pass s_tag s_status; do
          [[ -z "$s_server" ]] && continue
          local type_str="Socks5"
          local target_str="目标: ${s_server}:${s_port}"
          local tag_str="Tag: $s_tag"
          [[ ${#target_str} -gt 28 ]] && target_str="${target_str:0:25}..."
          [[ ${#tag_str} -gt 28 ]] && tag_str="${tag_str:0:25}..."
          printf " ${green}[%-2d]${plain}  %-16s  %-28s  %-28s  ${green}%s${plain}\n" \
            "$count" "$type_str" "$target_str" "$tag_str" "已配置"
          ((count++))
        done < "$SOCKS5_INST_FILE"
      fi

      if [[ $has_ss -eq 1 ]]; then
        while IFS='|' read -r s_server s_port s_method s_password s_tag s_status; do
          [[ -z "$s_server" ]] && continue
          local type_str="Shadowsocks"
          local target_str="目标: ${s_server}:${s_port}"
          local tag_str="Tag: $s_tag"
          [[ ${#target_str} -gt 28 ]] && target_str="${target_str:0:25}..."
          [[ ${#tag_str} -gt 28 ]] && tag_str="${tag_str:0:25}..."
          printf " ${green}[%-2d]${plain}  %-16s  %-28s  %-28s  ${green}%s${plain}\n" \
            "$count" "$type_str" "$target_str" "$tag_str" "已配置"
          ((count++))
        done < "$SS_INST_FILE"
      fi

      if [[ $has_wg -eq 1 ]]; then
        while IFS='|' read -r w_endpoint w_pvk w_addrs w_pbk w_psk w_res w_tag w_status; do
          [[ -z "$w_endpoint" ]] && continue
          local type_str="WireGuard"
          local target_str="目标: ${w_endpoint}"
          local tag_str="Tag: $w_tag"
          [[ ${#target_str} -gt 28 ]] && target_str="${target_str:0:25}..."
          [[ ${#tag_str} -gt 28 ]] && tag_str="${tag_str:0:25}..."
          printf " ${green}[%-2d]${plain}  %-16s  %-28s  %-28s  ${green}%s${plain}\n" \
            "$count" "$type_str" "$target_str" "$tag_str" "已配置"
          ((count++))
        done < "$WG_INST_FILE"
      fi

      if [[ $has_dns_sni -eq 1 ]]; then
        while IFS='|' read -r r_mode r_port r_target r_domains r_tag r_status r_rule_type; do
          [[ -z "$r_mode" ]] && continue
          local display_type="DNS代理"
          [[ "$r_mode" == "sni" ]] && display_type="SNI反代"
          local target_str="目标: $r_target"
          local tag_str="Tag: $r_tag"
          [[ ${#target_str} -gt 28 ]] && target_str="${target_str:0:25}..."
          [[ ${#tag_str} -gt 28 ]] && tag_str="${tag_str:0:25}..."
          printf " ${green}[%-2d]${plain}  %-16s  %-28s  %-28s  ${green}%s${plain}\n" \
            "$count" "$display_type" "$target_str" "$tag_str" "已配置"
          ((count++))
        done < "$DNS_SNI_INST_FILE"
      fi
      if [[ "$SHOW_PROTO_INFO" == "1" || "$SHOW_ROUTE_INFO" == "1" ]]; then
        echo -e "${blue}----------------------------------------------------------------------------------${plain}"
      fi
    fi
  fi

  # --- Section 4: Protocol Info ---
  if [[ "$SHOW_PROTO_INFO" == "1" ]]; then
    if [[ "$is_self_signed" = "true" ]]; then
      hy2_zs="自签证书"
    else
      hy2_zs="域名证书"
    fi
    # Argo detection
    argoym="未开启"
    local temp_argo_active=false
    local fixed_argo_active=false
    if [[ -n "$port_vm_ws" && -f "$SBFOLDER/argo.log" && -s "$SBFOLDER/argo.log" ]] && \
       ps -ef | grep -v grep | grep -q "cloudflared.*localhost:$port_vm_ws"; then
      temp_argo_active=true
    fi
    if [[ -f "$SBFOLDER/sbargoym.log" && -s "$SBFOLDER/sbargoym.log" ]] && \
       { systemctl is-active --quiet argo 2>/dev/null || rc-service argo status 2>/dev/null | grep -q "started"; }; then
      fixed_argo_active=true
    fi
    if $temp_argo_active || $fixed_argo_active; then
      argoym="已开启"
    fi

    local caddy_active=false
    [[ -f /usr/local/bin/caddy ]] && caddy_active=true

    print_protocol_line() {
      local name="$1"
      local port="$2"
      local extra="$3"
      local is_caddy_proto="${4:-false}"
      local tag="$5"
      local disp_port="$port"
      if $caddy_active && [[ "$is_caddy_proto" == "true" ]]; then
        local p_mode=$(get_proto_mode "$tag")
        if [[ "$p_mode" == "caddy" ]]; then
          disp_port="443 - ${port}"
        fi
      fi
      printf "🚀【 ${green}%-13s${plain} 】 端口:${yellow}%-11s${plain}  %s\n" "$name" "$disp_port" "$extra"
    }

    if [[ "$SHOW_ROUTE_INFO" == "1" ]]; then
      echo -e "Sing-box节点关键信息、已分流域名情况如下："
    else
      echo -e "Sing-box节点关键信息如下："
    fi

    if [[ -n "$port_vl_re" ]]; then
      print_protocol_line "VLESS-Reality" "$port_vl_re" "Reality伪装域名: $vl_name"
    fi
    if [[ -n "$port_vl_ws_tls" ]]; then
      print_protocol_line "VLESS-WS-TLS" "$port_vl_ws_tls" "证书形式:$hy2_zs  路径: /${path_vl_ws}" "true" "vless-ws-tls-sb"
    fi
    if [[ -n "$port_vl_hu_tls" ]]; then
      print_protocol_line "VLESS-HU-TLS" "$port_vl_hu_tls" "证书形式:$hy2_zs  路径: /${path_vl_hu}" "true" "vless-hu-tls-sb"
    fi
    if [[ -n "$port_vm_ws" ]]; then
      print_protocol_line "VMess-WS" "$port_vm_ws" "不开启 TLS  路径: /${path_vm_ws}  Argo状态:$argoym"
    fi
    if [[ -n "$port_vm_ws_tls" ]]; then
      print_protocol_line "VMess-WS-TLS" "$port_vm_ws_tls" "证书形式:$hy2_zs  路径: /${path_vm_ws_tls}" "true" "vmess-ws-tls-sb"
    fi
    if [[ -n "$port_vm_hu_tls" ]]; then
      print_protocol_line "VMess-HU-TLS" "$port_vm_hu_tls" "证书形式:$hy2_zs  路径: /${path_vm_hu_tls}" "true" "vmess-hu-tls-sb"
    fi
    if [[ -n "$port_tr_tls" ]]; then
      print_protocol_line "Trojan-TLS" "$port_tr_tls" "证书形式:$hy2_zs"
    fi
    if [[ -n "$port_tr_ws_tls" ]]; then
      print_protocol_line "Trojan-WS-TLS" "$port_tr_ws_tls" "证书形式:$hy2_zs  路径: /${path_tr_ws_tls}" "true" "trojan-ws-tls-sb"
    fi
    if [[ -n "$port_tr_hu_tls" ]]; then
      print_protocol_line "Trojan-HU-TLS" "$port_tr_hu_tls" "证书形式:$hy2_zs  路径: /${path_tr_hu_tls}" "true" "trojan-hu-tls-sb"
    fi
    if [[ -n "$port_ss" ]]; then
      print_protocol_line "Shadowsocks" "$port_ss" "加密: ${ss_method:-2022-blake3-aes-128-gcm}"
    fi
    if [[ -n "$port_hy2" ]]; then
      print_protocol_line "Hysteria 2" "$port_hy2" "证书形式:$hy2_zs  转发多端口: $hy2zfport"
    fi
    if [[ -n "$port_tu" ]]; then
      print_protocol_line "Tuic-v5" "$port_tu" "证书形式:$hy2_zs  转发多端口: $tu5zfport"
    fi
    if [[ -n "$port_an" ]]; then
      print_protocol_line "Anytls" "$port_an" "证书形式:$hy2_zs"
    fi
    if [[ -n "$port_vm_tcp" ]]; then
      print_protocol_line "VMess-TCP" "$port_vm_tcp" "不开启 TLS"
    fi
    if [[ -n "$port_vm_http" ]]; then
      print_protocol_line "VMess-HTTP" "$port_vm_http" "不开启 TLS (HTTP伪装)"
    fi
    if [[ -n "$port_vm_quic" ]]; then
      print_protocol_line "VMess-QUIC" "$port_vm_quic" "证书形式:$hy2_zs"
    fi
    if [[ -n "$port_vm_h2_tls" ]]; then
      print_protocol_line "VMess-H2-TLS" "$port_vm_h2_tls" "证书形式:$hy2_zs  路径: /${path_vm_h2_tls}" "true" "vmess-h2-tls-sb"
    fi
    if [[ -n "$port_vl_h2_tls" ]]; then
      print_protocol_line "VLESS-H2-TLS" "$port_vl_h2_tls" "证书形式:$hy2_zs  路径: /${path_vl_h2}" "true" "vless-h2-tls-sb"
    fi
    if [[ -n "$port_tr_h2_tls" ]]; then
      print_protocol_line "Trojan-H2-TLS" "$port_tr_h2_tls" "证书形式:$hy2_zs  路径: /${path_tr_h2_tls}" "true" "trojan-h2-tls-sb"
    fi
    if [[ -n "$port_vl_h2_re" ]]; then
      print_protocol_line "VLESS-H2-Re" "$port_vl_h2_re" "Reality伪装域名: $vl_name  路径: /${path_vl_h2_re}"
    fi
    if [[ -n "$port_socks" ]]; then
      print_protocol_line "Socks" "$port_socks" "用户: ${socks_username}"
    fi

    if [ "$argoym" = "已开启" ]; then
      if ps -ef 2>/dev/null | grep -q "[l]ocalhost:$port_vm_ws"; then
        echo -e "Argo临时域名：${yellow}$(argo_temp_domain)${plain}"
      fi
      if ps -ef 2>/dev/null | grep -q '[c]loudflared.*run'; then
        echo -e "Argo固定域名：${yellow}$(cat "$SBFOLDER/sbargoym.log" 2>/dev/null)${plain}"
      fi
    fi
  fi

  # --- Section 5: Route Info ---
  if [[ "$SHOW_ROUTE_INFO" == "1" ]]; then
    if [[ "$SHOW_PROTO_INFO" == "1" ]]; then
      echo "------------------------------------------------------------------------------------"
    elif [[ "$SHOW_OUTBOUND_INFO" != "1" ]]; then
      echo -e "Sing-box已分流域名情况如下："
    fi

    ww4="warp-wireguard-ipv4优先分流域名：$wfl4"
    ww6="warp-wireguard-ipv6优先分流域名：$wfl6"
    l4="VPS本地ipv4优先分流域名：$adfl4"
    l6="VPS本地ipv6优先分流域名：$adfl6"

    ymflzu=("ww4" "ww6" "l4" "l6")
    local all_unset=true
    for ymfl in "${ymflzu[@]}"; do
      if [[ ${!ymfl} != *"未"* ]]; then
        echo -e "${!ymfl}"
        all_unset=false
      fi
    done

    [[ -z "$extract_dom_jq" ]] && extract_dom_jq='[ (.domain_suffix // [])[]? | select(. != "DuolaD") ]'
    [[ -z "$extract_geo_jq" ]] && extract_geo_jq='[ (.geosite // [])[]?, ((.rule_set // [])[]? | select(type=="string" and startswith("geosite-")) | sub("^geosite-";"")) ] | map(select(. != "DuolaD"))'

    if [ -s "$WARP_INST_FILE" ]; then
      while IFS='|' read -r i_port i_type i_country i_tag i_status; do
        [[ -z "$i_port" || "$i_status" != "running" ]] && continue
        local cur_domain=$(echo "$clean_json" | jq -r --arg ob "$i_tag" "[ .route.rules[]? | select(.outbound == \$ob) | $extract_dom_jq ] | flatten | unique | join(\" \")" 2>/dev/null)
        local cur_geo=$(echo "$clean_json" | jq -r --arg ob "$i_tag" "[ .route.rules[]? | select(.outbound == \$ob) | $extract_geo_jq ] | flatten | unique | join(\" \")" 2>/dev/null)
        local cur_rule=""
        [[ -n "$cur_domain" ]] && cur_rule="$cur_domain"
        if [[ -n "$cur_geo" ]]; then
          [[ -n "$cur_rule" ]] && cur_rule="$cur_rule $cur_geo" || cur_rule="$cur_geo"
        fi
        if [[ -n "$cur_rule" ]]; then
          echo -e "动态 [Socks5代理] 通道 [${i_tag}] 分流域名：${yellow}已分流：$cur_rule${plain}"
          all_unset=false
        fi
      done < "$WARP_INST_FILE"
    fi

    if [ -s "$SOCKS5_INST_FILE" ]; then
      while IFS='|' read -r s_server s_port s_user s_pass s_tag s_status; do
        [[ -z "$s_server" || "$s_status" != "running" ]] && continue
        local cur_domain=$(echo "$clean_json" | jq -r --arg ob "$s_tag" "[ .route.rules[]? | select(.outbound == \$ob) | $extract_dom_jq ] | flatten | unique | join(\" \")" 2>/dev/null)
        local cur_geo=$(echo "$clean_json" | jq -r --arg ob "$s_tag" "[ .route.rules[]? | select(.outbound == \$ob) | $extract_geo_jq ] | flatten | unique | join(\" \")" 2>/dev/null)
        local cur_rule=""
        [[ -n "$cur_domain" ]] && cur_rule="$cur_domain"
        if [[ -n "$cur_geo" ]]; then
          [[ -n "$cur_rule" ]] && cur_rule="$cur_rule $cur_geo" || cur_rule="$cur_geo"
        fi
        if [[ -n "$cur_rule" ]]; then
          echo -e "动态 [Socks5代理] 通道 [${s_tag}] 分流域名：${yellow}已分流：$cur_rule${plain}"
          all_unset=false
        fi
      done < "$SOCKS5_INST_FILE"
    fi

    if [ -s "$SS_INST_FILE" ]; then
      while IFS='|' read -r s_server s_port s_method s_password s_tag s_status; do
        [[ -z "$s_server" || "$s_status" != "running" ]] && continue
        local cur_domain=$(echo "$clean_json" | jq -r --arg ob "$s_tag" "[ .route.rules[]? | select(.outbound == \$ob) | $extract_dom_jq ] | flatten | unique | join(\" \")" 2>/dev/null)
        local cur_geo=$(echo "$clean_json" | jq -r --arg ob "$s_tag" "[ .route.rules[]? | select(.outbound == \$ob) | $extract_geo_jq ] | flatten | unique | join(\" \")" 2>/dev/null)
        local cur_rule=""
        [[ -n "$cur_domain" ]] && cur_rule="$cur_domain"
        if [[ -n "$cur_geo" ]]; then
          [[ -n "$cur_rule" ]] && cur_rule="$cur_rule $cur_geo" || cur_rule="$cur_geo"
        fi
        if [[ -n "$cur_rule" ]]; then
          echo -e "动态 [Shadowsocks代理] 通道 [${s_tag}] 分流域名：${yellow}已分流：$cur_rule${plain}"
          all_unset=false
        fi
      done < "$SS_INST_FILE"
    fi

    if [ -s "$WG_INST_FILE" ]; then
      while IFS='|' read -r w_endpoint w_pvk w_addrs w_pbk w_psk w_res w_tag w_status; do
        [[ -z "$w_endpoint" || "$w_status" != "running" ]] && continue
        local cur_domain=$(echo "$clean_json" | jq -r --arg ob "$w_tag" "[ .route.rules[]? | select(.outbound == \$ob) | $extract_dom_jq ] | flatten | unique | join(\" \")" 2>/dev/null)
        local cur_geo=$(echo "$clean_json" | jq -r --arg ob "$w_tag" "[ .route.rules[]? | select(.outbound == \$ob) | $extract_geo_jq ] | flatten | unique | join(\" \")" 2>/dev/null)
        local cur_rule=""
        [[ -n "$cur_domain" ]] && cur_rule="$cur_domain"
        if [[ -n "$cur_geo" ]]; then
          [[ -n "$cur_rule" ]] && cur_rule="$cur_rule $cur_geo" || cur_rule="$cur_geo"
        fi
        if [[ -n "$cur_rule" ]]; then
          echo -e "动态 [WireGuard] 通道 [${w_tag}] 分流域名：${yellow}已分流：$cur_rule${plain}"
          all_unset=false
        fi
      done < "$WG_INST_FILE"
    fi

    if [ -s "$DNS_SNI_INST_FILE" ]; then
      while IFS='|' read -r r_mode r_port r_target r_domains r_tag r_status r_rule_type r_geosites; do
        [[ -z "$r_mode" || "$r_status" != "running" ]] && continue
        local dom_str=$(echo "$r_domains" | tr ',' ' ')
        local geo_str=$(echo "$r_geosites" | tr ',' ' ')
        local cur_rule=""
        [[ -n "$dom_str" ]] && cur_rule="$dom_str"
        [[ -n "$geo_str" ]] && { [[ -n "$cur_rule" ]] && cur_rule="$cur_rule $geo_str" || cur_rule="$geo_str"; }
        if [[ -n "$cur_rule" ]]; then
          local kind_desc="DNS代理"
          [[ "$r_mode" == "sni" ]] && kind_desc="SNI反代"
          echo -e "动态 [$kind_desc] 通道 [${r_tag}] 分流域名：${yellow}已分流：$cur_rule${plain}"
          all_unset=false
        fi
      done < "$DNS_SNI_INST_FILE"
    fi

    if $all_unset; then
      echo -e "未设置域名分流"
    fi
  fi
}

# --- Main Entry and Interface ---
installsingbox() {
  if [[ -f "$SBFOLDER/sb.json" ]]; then
    yellow "Sing-box 已安装，切勿重复安装！" && sleep 2 && sb
    return
  fi
  detect_system
  install_dependencies
  tun_check
  openyn
  inssb
  
  # Initialize flags for selected protocol combinations
  use_vl_re=false        # 1: VLESS-Reality
  use_vl_ws_tls=false    # 2: VLESS-WS-TLS
  use_vl_hu_tls=false    # 3: VLESS-HTTPUpgrade-TLS
  use_vm_ws=false        # 4: VMess-WS
  use_vm_ws_tls=false    # 5: VMess-WS-TLS
  use_vm_hu_tls=false    # 6: VMess-HTTPUpgrade-TLS
  use_tr_tls=false       # 7: Trojan-TLS
  use_tr_ws_tls=false    # 8: Trojan-WS-TLS
  use_tr_hu_tls=false    # 9: Trojan-HTTPUpgrade-TLS
  use_ss=false           # 10: Shadowsocks
  use_hy2=false          # 11: Hysteria2
  use_tu=false           # 12: TUIC
  use_an=false           # 13: AnyTLS
  use_vm_tcp=false       # 14: VMess-TCP
  use_vm_http=false      # 15: VMess-HTTP
  use_vm_quic=false      # 16: VMess-QUIC
  use_vm_h2_tls=false    # 17: VMess-H2-TLS
  use_vl_h2_tls=false    # 18: VLESS-H2-TLS
  use_tr_h2_tls=false    # 19: Trojan-H2-TLS
  use_vl_h2_re=false     # 20: VLESS-HTTP2-REALITY
  use_socks=false        # 21: Socks

  echo
  green "中国大陆直连推荐协议：Hysteria2、TUIC、VLESS-Reality、VMess-WS、VLESS-WS-TLS"
  green "海外直连推荐协议：Shadowsocks、Socks、VMess-WS、VLESS-WS-TLS"
  echo
  yellow "1：中国大陆推荐协议（回车默认）"
  yellow "2：海外直连推荐协议"
  yellow "3：自定义"
  readp "请选择【1-3】:" preset_choice
  if [[ -z "$preset_choice" || "$preset_choice" == "1" ]]; then
    use_hy2=true
    use_tu=true
    use_vl_re=true
    use_vm_ws=true
    use_vl_ws_tls=true
  elif [[ "$preset_choice" == "2" ]]; then
    use_ss=true
    use_socks=true
    use_vm_ws=true
    use_vl_ws_tls=true
  else
    echo
    green "请选择需要安装的协议组合 (回车默认安装 1 6 7 18 19，或输入数字并用空格分隔，如 1 17 18)"
    green "--- VLESS 组合 ---"
    yellow " 1：VLESS-Reality (Vision + TCP)"
    yellow " 2：VLESS-WS-TLS (VLESS over WebSocket + TLS)"
    yellow " 3：VLESS-HTTPUpgrade-TLS (VLESS over HTTPUpgrade + TLS)"
    yellow " 4：VLESS-H2-TLS (VLESS over HTTP/2 + TLS)"
    yellow " 5：VLESS-HTTP2-REALITY (VLESS over HTTP/2 + REALITY)"
    green "--- VMess 组合 ---"
    yellow " 6：VMess-WS (VMess over WebSocket，不启用 TLS)"
    yellow " 7：VMess-WS-TLS (VMess over WebSocket + TLS)"
    yellow " 8：VMess-HTTPUpgrade-TLS (VMess over HTTPUpgrade + TLS)"
    yellow " 9：VMess-TCP (VMess over TCP，不启用 TLS)"
    yellow "10：VMess-HTTP (VMess over HTTP，不启用 TLS)"
    yellow "11：VMess-QUIC (VMess over QUIC，启用 TLS)"
    yellow "12：VMess-H2-TLS (VMess over HTTP/2 + TLS)"
    green "--- Trojan 组合 ---"
    yellow "13：Trojan-TLS (Trojan over TCP + TLS)"
    yellow "14：Trojan-WS-TLS (Trojan over WebSocket + TLS)"
    yellow "15：Trojan-HTTPUpgrade-TLS (Trojan over HTTPUpgrade + TLS)"
    yellow "16：Trojan-H2-TLS (Trojan over HTTP/2 + TLS)"
    green "--- 其他经典/高速协议 ---"
    yellow "17：Shadowsocks (Shadowsocks 多种加密)"
    yellow "18：Hysteria2 (QUIC/UDP)"
    yellow "19：TUIC (QUIC/UDP)"
    yellow "20：AnyTLS"
    yellow "21：Socks (Socks5 代理服务)"
    readp "请选择【1-21】:" select_proto
    if [[ -z "$select_proto" ]]; then
      use_vl_re=true
      use_vm_ws=true
      use_vm_ws_tls=true
      use_hy2=true
      use_tu=true
    else
      read -r -a proto_arr <<< "$select_proto"
      for item in "${proto_arr[@]}"; do
        item=$(echo "$item" | xargs)
        case "$item" in
          1) use_vl_re=true ;;
          2) use_vl_ws_tls=true ;;
          3) use_vl_hu_tls=true ;;
          4) use_vl_h2_tls=true ;;
          5) use_vl_h2_re=true ;;
          6) use_vm_ws=true ;;
          7) use_vm_ws_tls=true ;;
          8) use_vm_hu_tls=true ;;
          9) use_vm_tcp=true ;;
          10) use_vm_http=true ;;
          11) use_vm_quic=true ;;
          12) use_vm_h2_tls=true ;;
          13) use_tr_tls=true ;;
          14) use_tr_ws_tls=true ;;
          15) use_tr_hu_tls=true ;;
          16) use_tr_h2_tls=true ;;
          17) use_ss=true ;;
          18) use_hy2=true ;;
          19) use_tu=true ;;
          20) use_an=true ;;
          21) use_socks=true ;;
        esac
      done
    fi
  fi

  # Fallback if nothing was selected
  if [[ "$use_vl_re" = "false" && "$use_vl_ws_tls" = "false" && "$use_vl_hu_tls" = "false" && \
        "$use_vm_ws" = "false" && "$use_vm_ws_tls" = "false" && "$use_vm_hu_tls" = "false" && \
        "$use_tr_tls" = "false" && "$use_tr_ws_tls" = "false" && "$use_tr_hu_tls" = "false" && \
        "$use_ss" = "false" && "$use_hy2" = "false" && "$use_tu" = "false" && "$use_an" = "false" && \
        "$use_vm_tcp" = "false" && "$use_vm_http" = "false" && "$use_vm_quic" = "false" && \
        "$use_vm_h2_tls" = "false" && "$use_vl_h2_tls" = "false" && "$use_tr_h2_tls" = "false" && \
        "$use_vl_h2_re" = "false" && "$use_socks" = "false" ]]; then
    yellow "未选择任何协议，默认启用 VLESS-Reality 和 Hysteria2"
    use_vl_re=true
    use_hy2=true
  fi

  if [[ "$use_ss" = "true" ]]; then
    echo
    green "请选择 Shadowsocks 加密方法："
    yellow "1：2022-blake3-aes-128-gcm (默认)"
    yellow "2：2022-blake3-aes-256-gcm"
    yellow "3：2022-blake3-chacha20-poly1305"
    yellow "4：aes-128-gcm"
    yellow "5：aes-256-gcm"
    yellow "6：chacha20-ietf-poly1305"
    yellow "7：xchacha20-ietf-poly1305"
    readp "请选择【1-7】:" ss_method_choice
    case "$ss_method_choice" in
      2) ss_method="2022-blake3-aes-256-gcm" ;;
      3) ss_method="2022-blake3-chacha20-poly1305" ;;
      4) ss_method="aes-128-gcm" ;;
      5) ss_method="aes-256-gcm" ;;
      6) ss_method="chacha20-ietf-poly1305" ;;
      7) ss_method="xchacha20-ietf-poly1305" ;;
      *) ss_method="2022-blake3-aes-128-gcm" ;;
    esac
    
    if [[ "$ss_method" == *"256"* || "$ss_method" == *"chacha20"* ]]; then
      ss_password=$("$SBFOLDER/sing-box" generate rand 32 --base64)
    else
      ss_password=$("$SBFOLDER/sing-box" generate rand 16 --base64)
    fi
  fi

  # Check if Reality, WS, HTTPUpgrade, or H2 transport is chosen
  local need_caddy_check=false
  if [[ "$use_vl_re" = "true" || "$use_vl_h2_re" = "true" || \
        "$use_vl_ws_tls" = "true" || "$use_vl_hu_tls" = "true" || "$use_vl_h2_tls" = "true" || \
        "$use_vm_ws" = "true" || "$use_vm_ws_tls" = "true" || "$use_vm_hu_tls" = "true" || "$use_vm_h2_tls" = "true" || \
        "$use_tr_ws_tls" = "true" || "$use_tr_hu_tls" = "true" || "$use_tr_h2_tls" = "true" ]]; then
    need_caddy_check=true
  fi

  use_caddy=false
  cert_type="self"
  ym_domain=""
  
  if $need_caddy_check; then
    local need_tls_caddy=false
    if [[ "$use_vl_ws_tls" = "true" || "$use_vl_hu_tls" = "true" || "$use_vl_h2_tls" = "true" || \
          "$use_vm_ws_tls" = "true" || "$use_vm_hu_tls" = "true" || "$use_vm_h2_tls" = "true" || \
          "$use_tr_ws_tls" = "true" || "$use_tr_hu_tls" = "true" || "$use_tr_h2_tls" = "true" ]]; then
      need_tls_caddy=true
    fi

    local port_443_in_use=false
    if ss -tunlp | grep -q -E ":443\b"; then
      port_443_in_use=true
    fi

    if $port_443_in_use; then
      echo
      yellow "警告：检测到端口 443 已被占用。"
      green "是否选择不使用 443 标准端口，转而直连 Sing-Box？"
      yellow "1：是，不使用 443 标准端口，转而直连 Sing-Box (回车默认)"
      yellow "2：否，回到协议选择界面"
      readp "请选择【1-2】:" caddy_choice
      if [[ "$caddy_choice" = "2" ]]; then
        installsingbox
        return
      else
        use_caddy=false
      fi
    else
      if $need_tls_caddy; then
        use_caddy=true
      fi
    fi
    
    if [[ "$use_caddy" == "true" ]]; then
      local cur_self_dom=$(get_self_domain)
      echo
      green "请选择 SSL 证书类型："
      yellow "1: 自签证书 ($cur_self_dom) (回车默认)"
      yellow "2: 纯 IP 证书 (由 Let's Encrypt 签发，需确保 VPS 80 端口开放且未被防火墙阻断)"
      yellow "3: 域名证书 (自动 ACME 申请，自备已解析的域名)"
      readp "请选择【1-3】:" cert_menu
      case "$cert_menu" in
        2)
          cert_type="ip"
          select_ip_cert_mode
          ;;
        3)
          cert_type="domain"
          while true; do
            readp "请输入解析至当前 VPS 的域名:" ym_domain
            if [[ -z "$ym_domain" ]]; then
              red "域名不能为空，请重新输入！"
            else
              local resolved_ip=$(dig +short "$ym_domain" 2>/dev/null || nslookup "$ym_domain" 2>/dev/null | awk '/Address:/ {print $2}' | tail -n 1)
              if [[ -z "$resolved_ip" ]]; then
                resolved_ip=$(ping -c 1 -W 2 "$ym_domain" 2>/dev/null | head -n 1 | grep -oE '[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+')
              fi
              local server_ip=$(get_server_ip)
              if [[ -z "$resolved_ip" || "$resolved_ip" != "$server_ip" ]]; then
                red "检测到域名 $ym_domain 未解析到当前 VPS 外部 IP $server_ip (解析到的 IP 是: ${resolved_ip:-无})。"
                yellow "请先确保域名解析生效，或者输入 y 忽略并强制继续："
                readp "忽略并继续？[Y/N]:" force_dns
                if [[ "$force_dns" =~ ^[Yy]$ ]]; then
                  break
                fi
              else
                blue "域名解析检测通过！"
                break
              fi
            fi
          done
          mkdir -p /var/Sing-Box-DuolaD
          echo "$ym_domain" > /var/Sing-Box-DuolaD/domain.log
          ;;
        *)
          cert_type="self"
          readp "请输入自签证书伪装域名 (回车默认使用 $cur_self_dom):" custom_self_dom
          local self_dom=${custom_self_dom:-$cur_self_dom}
          mkdir -p /var/Sing-Box-DuolaD
          echo "$self_dom" > /var/Sing-Box-DuolaD/self_domain.log
          ;;
      esac
    fi
  fi

  if [[ "$use_vl_re" = "true" || "$use_vl_h2_re" = "true" ]]; then
    echo
    readp "请输入 Reality 伪装域名/SNI (回车默认使用 www.samsung.com):" input_vl_re
    ym_vl_re=${input_vl_re:-www.samsung.com}
    # Reality public/private keys
    reality_keys=$("$SBFOLDER/sing-box" generate reality-keypair)
    private_key=$(echo "$reality_keys" | awk '/PrivateKey/{print $NF}' | tr -d '"')
    public_key=$(echo "$reality_keys" | awk '/PublicKey/{print $NF}' | tr -d '"')
    echo "$private_key" > "$SBFOLDER/reality_private.key"
    echo "$public_key" > "$SBFOLDER/public.key"
    short_id=$(openssl rand -hex 8)
    local reality_kex=""
    select_reality_kex "Reality"
    echo "$reality_kex" > "$SBFOLDER/reality_kex_vl_re.txt"
    echo "$reality_kex" > "$SBFOLDER/reality_kex_vl_h2_re.txt"
    init_reality_fps
  fi
  
  if [[ "$use_vl_ws_tls" = "true" || "$use_vl_hu_tls" = "true" || \
        "$use_vm_ws_tls" = "true" || "$use_vm_hu_tls" = "true" || \
        "$use_tr_tls" = "true" || "$use_tr_ws_tls" = "true" || "$use_tr_hu_tls" = "true" || \
        "$use_hy2" = "true" || "$use_tu" = "true" || "$use_an" = "true" || \
        "$use_vm_quic" = "true" || "$use_vm_h2_tls" = "true" || \
        "$use_vl_h2_tls" = "true" || "$use_tr_h2_tls" = "true" ]]; then
    if [[ "$use_caddy" == "true" ]]; then
      setup_caddy_cert
    else
      inscertificate
    fi
  fi
  insport
  
  pvk="g9I2sgUH6OCbIBTehkEfVEnuvInHYZvPOFhWchMLSc4="
  v6="2606:4700:110:860e:738f:b37:f15:d38d"
  res="[33,217,129]"
  
  detect_network_settings
  # 每台服务器使用独立的 WARP 账户，注册失败时才使用上面的公共账户
  local warp_try warp_registered=""
  for warp_try in 1 2 3; do
    warpwg && warp_registered=1 && break
    [ "$warp_try" -lt 3 ] && sleep 2
  done
  if [ -n "$warp_registered" ]; then
    green "已注册独立的 WARP 账户"
  else
    yellow "WARP 账户注册失败，暂时使用公共账户，可稍后在 WARP WireGuard 设置中更换"
  fi
  green "正在检测内置 WARP 出口 (最多约 1 分钟)..."
  if select_warp_peer; then
    green "内置 WARP 出口可用，对端：$endip 端口 $endport"
  else
    yellow "内置 WARP 出口暂时不通，不影响其他功能；设置 WARP 分流后会自动检测并重试"
  fi
  inssbjsonser
  sbservice
  caddyservice
  if [[ "$use_caddy" == "true" && ! -f /usr/local/bin/caddy ]]; then
    yellow "没有安装 Caddy，已改为直连 Sing-Box，之后可以在【修改现有协议配置】中切换到反代"
    use_caddy="false"
    repair_proto_modes
  fi
  get_script_release_info
  [[ -n "$SCRIPT_VERSION" ]] && echo "$SCRIPT_VERSION" > "$SBFOLDER/v" || ([[ -n "$latestV" ]] && echo "$latestV" > "$SBFOLDER/v")
  lnsb
  cronsb
  
  wgcfgo
  sbshare "install"
  
  blue "Sing-box脚本安装成功，脚本快捷方式：sb"
  if [[ "$use_caddy" == "true" ]] && ! $caddy_ok; then
    red "但 Caddy 没有正常运行，使用 443 反代的节点暂时无法连接，请查看上面的错误"
  fi
  cronsb
}

sb() {
  clear
  detect_system
  load_display_settings
  [[ -f "$SBFOLDER/sb.json" && ! -s "$SCRIPT_SHORTCUT" ]] && lnsb
  white "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~" 
  echo -e "${bblue}   _____ _             _                  ${plain}"
  echo -e "${bblue}  / ____(_)           | |                 ${plain}"
  echo -e "${bblue} | (___  _ _ __   __ _| |__   _____  __   ${plain}"
  echo -e "${bblue}  \\___ \\| | '_ \\ / _\` | '_ \\ / _ \\ \\/ /   ${plain}"
  echo -e "${bblue}  ____) | | | | | (_| | |_) | (_) >  <    ${plain}"
  echo -e "${bblue} |_____/|_|_| |_|\\__, |_.__/ \\___/_/\\_\\   ${plain}"
  echo -e "${bblue}                  __/ |                   ${plain}"
  echo -e "${bblue}                 |___/                    ${plain}"
  white "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~" 
  white "脚本作者: 哆啦D夢|DuolaD"
  white "GitHub主页: https://github.com/DuolaD"
  white "--------------------------------------------------------------------------------"
  white "可能是你用过功能最强大的Sing-Box部署脚本"
  white "脚本快捷方式：sb"
  red "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~"
  green " 1. 一键安装 Sing-box" 
  green " 2. 删除卸载 Sing-box"
  white "--------------------------------------------------------------------------------"
  green " 3. 变更高级配置【协议/证书/Argo/IP优先/WARP/CDN】" 
  green " 4. 更改主端口/添加多端口跳跃复用" 
  green " 5. 域名分流设置"
  green " 6. 关闭/重启 Sing-box"   
  green " 7. 更新 Sing-box 脚本"
  green " 8. 更新/切换/指定 Sing-box 内核版本，更新 Caddy"
  white "--------------------------------------------------------------------------------"
  green " 9. 刷新并查看节点 【Mihomo/SFA+SFI+SFW三合一配置/分享链接】"
  green "10. 查看运行日志 (Sing-box / 本地代理 / Argo)"
  green "11. 更改系统设置"
  green "12. 管理 Cloudflare WARP"
  green "13. 管理出栈设置"
  green "14. 更换IP刷新本地IP、调整 IPv4 / IPv6 配置输出"
  white "--------------------------------------------------------------------------------"
  green " 0. 退出脚本"
  red "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~"
  
  if [[ "$SHOW_VER_INFO" == "1" ]]; then
    get_script_release_info
    insV="${SCRIPT_VERSION:-$(cat "$SBFOLDER/v" 2>/dev/null)}"
    if [ -f "$SBFOLDER/sb.json" ]; then
      if [ -n "$insV" ] && [ "$insV" = "$latestV" ]; then
        echo -e "当前 Sing-box 脚本最新版：${bblue}${insV}${plain} (已安装)"
      else
        echo -e "当前 Sing-box 脚本版本号：${bblue}${insV}${plain}"
        echo -e "检测到最新 Sing-box 脚本版本号：${yellow}${latestV}${plain} (可选择7进行更新)"
        if [ -n "$release_body" ]; then
          echo -e "${yellow}--- Releases 更新内容 ---${plain}"
          echo -e "${yellow}${release_body}${plain}"
        fi
      fi
    else
      if [ -n "$insV" ] && [ "$insV" != "$latestV" ]; then
        echo -e "当前 Sing-box 脚本版本号：${bblue}${insV}${plain}"
        echo -e "检测到最新 Sing-box 脚本 Release 版本号：${yellow}${latestV}${plain}"
      else
        echo -e "当前 Sing-box 脚本最新 Release 版本号：${bblue}${latestV}${plain}"
      fi
      yellow "未安装 Sing-box 脚本！请先选择 1 安装"
    fi
    
    lapre
    if [ -f "$SBFOLDER/sb.json" ]; then
      if [[ $inscore =~ ^[0-9.]+$ ]]; then
        if [ "${inscore}" = "${latcore}" ]; then
          echo -e "\n当前 Sing-box 最新正式版内核：${bblue}${inscore}${plain} (已安装)"
          echo -e "当前 Sing-box 最新测试版内核：${bblue}${precore}${plain} (可切换)"
        else
          echo -e "\n当前 Sing-box 已安装正式版内核：${bblue}${inscore}${plain}"
          echo -e "检测到最新 Sing-box 正式版内核：${yellow}${latcore}${plain} (可选择8进行更新)"
          echo -e "\n当前 Sing-box 最新测试版内核：${bblue}${precore}${plain} (可切换)"
        fi
      else
        if [ "${inscore}" = "${precore}" ]; then
          echo -e "\n当前 Sing-box 最新测试版内核：${bblue}${inscore}${plain} (已安装)"
          echo -e "当前 Sing-box 最新正式版内核：${bblue}${latcore}${plain} (可切换)"
        else
          echo -e "\n当前 Sing-box 已安装测试版内核：${bblue}${inscore}${plain}"
          echo -e "检测到最新 Sing-box 测试版内核：${yellow}${precore}${plain} (可选择8进行更新)"
          echo -e "\n当前 Sing-box 最新正式版内核：${bblue}${latcore}${plain} (可切换)"
        fi
      fi
      if [[ -f /usr/local/bin/caddy ]] && caddy_outdated; then
        echo -e "\n当前 Caddy 版本：${bblue}$(installed_caddy_version)${plain}，可更新到 ${yellow}${CADDY_VERSION}${plain} (可选择8进行更新)"
      fi
    else
      echo -e "\n当前 Sing-box 最新正式版内核：${bblue}${latcore}${plain}"
      echo -e "当前 Sing-box 最新测试版内核：${bblue}${precore}${plain}"
    fi
  fi
  
  if [[ "$SHOW_VPS_INFO" == "1" ]]; then
    if [[ "$SHOW_VER_INFO" == "1" ]]; then
      red "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~"
    fi
    echo -e "VPS状态如下："
    echo -e "系统:$blue$op$plain  \c";echo -e "内核:$blue$version$plain  \c";echo -e "处理器:$blue$cpu$plain  \c";echo -e "虚拟化:$blue$vi$plain  \c";echo -e "BBR算法:$blue$bbr$plain"
    v4v6
    if [[ "$v6" == "2a09"* ]]; then
      w6="【WARP】"
    fi
    if [[ "$v4" == "104.28"* ]]; then
      w4="【WARP】"
    fi
    [[ -z $v4 ]] && showv4='IPv4地址丢失，请切换至IPv6或者重装Sing-box' || showv4=$v4$w4
    [[ -z $v6 ]] && showv6='IPv6地址丢失，请切换至IPv4或者重装Sing-box' || showv6=$v6$w6
    if [[ -z $v4 ]]; then
      vps_ipv4='无 IPv4'      
      vps_ipv6="$v6"
      location="$v6dq"
    elif [[ -n $v4 &&  -n $v6 ]]; then
      vps_ipv4="$v4"    
      vps_ipv6="$v6"
      location="$v4dq"
    else
      vps_ipv4="$v4"    
      vps_ipv6='无 IPv6'
      location="$v4dq"
    fi
    echo -e "本地 IPv4 地址：$blue$vps_ipv4$w4$plain   本地 IPv6 地址：$blue$vps_ipv6$w6$plain"
    echo -e "服务器地区：$blue$location$plain"
    
    if [ -f "$SBFOLDER/sb.json" ]; then
      local v4_6=""
      rpip=$(strip_json_comments "$SBFOLDER/sb.json" | jq -r '
        [
          (.route.rules[]? | select(.action == "resolve" and .strategy != null and .domain_suffix == null and .rule_set == null and .geosite == null and .domain == null) | .strategy),
          (.route.rules[]? | select(.strategy != null and .domain_suffix == null and .rule_set == null and .geosite == null and .domain == null) | .strategy),
          (.dns.strategy? // empty),
          (.outbounds[]? | select(.domain_strategy != null) | .domain_strategy)
        ] | map(select(. != null and . != "")) | first // empty
      ' 2>/dev/null)
      if [[ $rpip = 'prefer_ipv6' ]]; then
        v4_6="IPv6 优先出站($showv6)"
      elif [[ $rpip = 'prefer_ipv4' ]]; then
        v4_6="IPv4 优先出站($showv4)"
      elif [[ $rpip = 'ipv4_only' ]]; then
        v4_6="仅 IPv4 出站($showv4)"
      elif [[ $rpip = 'ipv6_only' ]]; then
        v4_6="仅 IPv6 出站($showv6)"
      else
        v4_6="默认/未设置"
      fi
      echo -e "代理IP优先级：$blue$v4_6$plain"
    fi
  fi
  
  if command -v apk >/dev/null 2>&1; then
    status_cmd="sb_openrc_status"
    status_pattern="started"
  else
    status_cmd="systemctl is-active sing-box"
    status_pattern="active"
  fi
  
  if [[ -n $($status_cmd 2>/dev/null | grep -w "$status_pattern") && -f "$SBFOLDER/sb.json" ]]; then
    echo -e "Sing-box状态：$blue运行中$plain"
  elif [[ -z $($status_cmd 2>/dev/null | grep -w "$status_pattern") && -f "$SBFOLDER/sb.json" ]]; then
    echo -e "Sing-box状态：$yellow未启动，选择10查看日志并反馈，建议切换正式版内核或卸载重装脚本$plain"
  else
    echo -e "Sing-box状态：$red未安装$plain"
  fi
  if [[ -f "$SBFOLDER/sb.json" ]] && ! caddy_running && has_caddy_proto; then
    echo -e "Caddy状态：$yellow未运行，使用 443 反代的节点无法连接，可选择6重启$plain"
  fi
  
  if [[ "$SHOW_OUTBOUND_INFO" == "1" || "$SHOW_PROTO_INFO" == "1" || "$SHOW_ROUTE_INFO" == "1" ]]; then
    red "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~"
    if [ -f "$SBFOLDER/sb.json" ]; then
      showprotocol
    fi
  fi
  red "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~"
  echo
  readp "请输入数字【0-14】:" Input
  case "$Input" in  
     1 ) installsingbox ;;
     2 ) unins ;;
     3 ) changeserv ;;
     4 ) changeport ;;
     5 ) changefl ;;
     6 ) stclre ;;
     7 ) upscript ;; 
     8 ) upsbcroe ;;
     9 ) clash_sb_share ;;
    10 ) sblog ;;
    11 ) system_settings ;;
    12 ) cfwarp ;;
    13 ) inswarpplus ;;
    14 ) wgcfgo && sbshare ;;
     * ) exit ;;
  esac
}

# Start the script TUI
if [ -f "$SBFOLDER/sb.json" ]; then
  sync_openrc_services
  dedupe_outbounds
  migrate_proxy_instances
  migrate_warp_health
  sync_health_service
  sync_argo_temp
  repair_caddy_self_cert
  migrate_cert_renewal
  migrate_h2_host
  repair_proto_modes
  repair_proto_paths
fi
sb
