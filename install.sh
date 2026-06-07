#!/usr/bin/env bash
set -Eeuo pipefail

VERSION="0.1.0"

# 上传到 GitHub 后，请把这里替换为本脚本的 Raw 地址。
# 例如：https://raw.githubusercontent.com/用户名/仓库/main/install.sh
SCRIPT_URL="${ENC_SCRIPT_URL:-https://raw.githubusercontent.com/DarkJimiHole/vless-encryption-vision/main/install.sh}"

BIN_PATH="/usr/local/bin/enc"
CONFIG_DIR="/usr/local/etc/xray"
CONFIG_FILE="${CONFIG_DIR}/config.json"
META_FILE="${CONFIG_DIR}/enc-nodes.json"
SERVICE_NAME="xray"
INSTALL_SCRIPT_URL="https://github.com/XTLS/Xray-install/raw/main/install-release.sh"

if [[ -t 1 ]]; then
    RED=$'\033[31m'
    GREEN=$'\033[32m'
    YELLOW=$'\033[33m'
    BLUE=$'\033[34m'
    CYAN=$'\033[36m'
    BOLD=$'\033[1m'
    RESET=$'\033[0m'
else
    RED=""
    GREEN=""
    YELLOW=""
    BLUE=""
    CYAN=""
    BOLD=""
    RESET=""
fi

ok() { printf '%s\n' "${GREEN}$*${RESET}" >&2; }
warn() { printf '%s\n' "${YELLOW}$*${RESET}" >&2; }
err() { printf '%s\n' "${RED}$*${RESET}" >&2; }
info() { printf '%s\n' "${CYAN}$*${RESET}" >&2; }

clear_screen() {
    command -v clear >/dev/null 2>&1 && clear || printf '\033c'
}

pause() {
    printf '\n'
    read -r -p "按回车键返回菜单..." _
}

need_root() {
    if [[ "${EUID}" -ne 0 ]]; then
        err "请使用 root 用户运行。"
        exit 1
    fi
}

has_cmd() {
    command -v "$1" >/dev/null 2>&1
}

xray_bin() {
    if has_cmd xray; then
        command -v xray
    elif [[ -x /usr/local/bin/xray ]]; then
        printf '%s\n' "/usr/local/bin/xray"
    else
        printf '%s\n' "xray"
    fi
}

manager_installed() {
    [[ -x "${BIN_PATH}" && -f "${META_FILE}" ]]
}

xray_installed() {
    has_cmd xray || [[ -x /usr/local/bin/xray ]]
}

service_active() {
    has_cmd systemctl && systemctl is-active --quiet "${SERVICE_NAME}" 2>/dev/null
}

service_status_text() {
    if service_active; then
        printf '%s运行中%s' "${GREEN}" "${RESET}"
    elif xray_installed; then
        printf '%s未运行%s' "${RED}" "${RESET}"
    else
        printf '%s未安装%s' "${YELLOW}" "${RESET}"
    fi
}

install_status_text() {
    if manager_installed && xray_installed; then
        printf '%s已安装%s' "${GREEN}" "${RESET}"
    else
        printf '%s未安装%s' "${YELLOW}" "${RESET}"
    fi
}

node_count() {
    if [[ -f "${META_FILE}" ]] && has_cmd jq; then
        jq -r 'if type == "object" and ((.nodes // []) | type == "array") then ((.nodes // []) | map(select(type == "object")) | length) else 0 end' "${META_FILE}" 2>/dev/null || printf '0'
    else
        printf '0'
    fi
}

meta_schema_valid() {
    [[ -f "${META_FILE}" ]] || return 1
    has_cmd jq || return 1

    jq -e 'if type == "object" then ((.nodes // []) | type == "array") else false end' "${META_FILE}" >/dev/null 2>&1
}

write_empty_meta() {
    local tmp
    tmp="$(mktemp)"
    jq -n '{managedBy:"enc", version:1, logLevel:"error", nodes:[]}' >"${tmp}"
    install -m 600 "${tmp}" "${META_FILE}"
    rm -f "${tmp}"
}

ensure_meta_file() {
    mkdir -p "${CONFIG_DIR}"

    if [[ ! -f "${META_FILE}" ]]; then
        write_empty_meta
        return 0
    fi

    if meta_schema_valid; then
        return 0
    fi

    write_empty_meta
}

require_installed() {
    if ! manager_installed || ! xray_installed; then
        err "尚未安装，请先执行：1. 安装"
        return 1
    fi
}

detect_package_manager() {
    if has_cmd apt-get; then
        printf '%s\n' "apt"
    elif has_cmd dnf; then
        printf '%s\n' "dnf"
    elif has_cmd yum; then
        printf '%s\n' "yum"
    elif has_cmd apk; then
        printf '%s\n' "apk"
    else
        printf '%s\n' ""
    fi
}

install_packages() {
    local pm
    local log
    pm="$(detect_package_manager)"
    log="$(mktemp)"

    case "${pm}" in
        apt)
            if apt-get update -y >"${log}" 2>&1 && DEBIAN_FRONTEND=noninteractive apt-get install -y curl ca-certificates jq coreutils iproute2 >>"${log}" 2>&1; then
                rm -f "${log}"
                ok "依赖安装完成。"
                return 0
            fi
            ;;
        dnf)
            if dnf install -y curl ca-certificates jq coreutils iproute >"${log}" 2>&1; then
                rm -f "${log}"
                ok "依赖安装完成。"
                return 0
            fi
            ;;
        yum)
            if yum install -y curl ca-certificates jq coreutils iproute >"${log}" 2>&1; then
                rm -f "${log}"
                ok "依赖安装完成。"
                return 0
            fi
            ;;
        apk)
            if apk add --no-cache curl ca-certificates jq coreutils iproute2 >"${log}" 2>&1; then
                rm -f "${log}"
                ok "依赖安装完成。"
                return 0
            fi
            ;;
        *)
            rm -f "${log}"
            err "未识别包管理器，请先手动安装 curl、jq、iproute2。"
            return 1
            ;;
    esac

    err "依赖安装失败，最近日志如下："
    tail -n 30 "${log}" 2>/dev/null || true
    rm -f "${log}"
    return 1
}

ensure_dependencies() {
    local missing=()

    has_cmd curl || missing+=("curl")
    has_cmd jq || missing+=("jq")
    has_cmd ip || missing+=("iproute2")

    if ((${#missing[@]} > 0)); then
        warn "正在安装依赖：${missing[*]}"
        install_packages
    fi
}

install_xray_core() {
    local installer log version

    if xray_installed && "$(xray_bin)" help mlkem768 >/dev/null 2>&1; then
        ok "Xray 已安装，且支持 VLESS Encryption。"
        return 0
    fi

    info "正在安装 / 更新 Xray..."
    installer="$(mktemp)"
    log="$(mktemp)"

    if ! curl -fsSL "${INSTALL_SCRIPT_URL}" -o "${installer}" >"${log}" 2>&1; then
        err "Xray 安装脚本下载失败，最近日志如下："
        tail -n 30 "${log}" 2>/dev/null || true
        rm -f "${installer}" "${log}"
        return 1
    fi

    if ! bash "${installer}" install >"${log}" 2>&1; then
        err "Xray 安装失败，最近日志如下："
        tail -n 40 "${log}" 2>/dev/null || true
        rm -f "${installer}" "${log}"
        return 1
    fi

    rm -f "${installer}" "${log}"

    if ! xray_installed; then
        err "Xray 安装失败。"
        return 1
    fi

    if ! "$(xray_bin)" help mlkem768 >/dev/null 2>&1; then
        err "当前 Xray 不支持 VLESS Encryption，请确认版本不低于 v25.9.5。"
        return 1
    fi

    version="$("$(xray_bin)" version 2>/dev/null | head -n 1 || true)"
    ok "${version:-Xray installed}"
}

show_install_paths() {
    info "xray: /usr/local/bin/xray"
    info "config: ${CONFIG_FILE}"
    info "data: ${META_FILE}"
    info "log: /var/log/xray/error.log"
    info "command: ${BIN_PATH}"
}

install_self() {
    local tmp
    tmp="$(mktemp)"

    if [[ -x "${BIN_PATH}" && "${BASH_SOURCE[0]}" == "${BIN_PATH}" ]]; then
        rm -f "${tmp}"
        ok "enc 命令已安装：${BIN_PATH}"
        return 0
    fi

    if [[ "${SCRIPT_URL}" != *"REPLACE_ME"* ]]; then
        info "正在安装 enc 命令..."
        if curl -fsSL "${SCRIPT_URL}" -o "${tmp}" && install -m 755 "${tmp}" "${BIN_PATH}"; then
            rm -f "${tmp}"
            ok "enc 命令已安装：${BIN_PATH}"
            return 0
        fi
        warn "无法从 Raw 地址安装 enc，尝试使用当前脚本。"
    fi

    if [[ -r "${BASH_SOURCE[0]}" && "${BASH_SOURCE[0]}" != "${BIN_PATH}" ]]; then
        if install -m 755 "${BASH_SOURCE[0]}" "${BIN_PATH}" 2>/dev/null; then
            rm -f "${tmp}"
            ok "enc 命令已安装：${BIN_PATH}"
            return 0
        fi
    fi

    rm -f "${tmp}"
    warn "未能自动安装 enc 命令。请把 SCRIPT_URL 替换为 GitHub Raw 地址后重新执行。"
    return 1
}

init_files() {
    mkdir -p "${CONFIG_DIR}"

    ensure_meta_file
    render_config
}

render_config() {
    local tmp test_log
    ensure_meta_file
    tmp="$(mktemp "${TMPDIR:-/tmp}/enc-config.XXXXXX.json")"

    jq '
      {
        log: {
          loglevel: (.logLevel // "error")
        },
        inbounds: [
          (.nodes // [])[] | select(type == "object") | {
            tag: ("enc-" + (.port | tostring)),
            listen: .listen,
            port: .port,
            protocol: "vless",
            settings: {
              decryption: (if ((.serverKey // "") != "") then ("mlkem768x25519plus." + (.appearance // "random") + "." + (.ticket // "600s") + "." + .serverKey) else .decryption end),
              clients: [
                ({
                  id: .id,
                  level: 0,
                  email: ("enc-" + (.port | tostring))
                } + (if ((.flow // "") == "") then {} else {flow: .flow} end))
              ]
            },
            streamSettings: {
              network: "raw",
              security: "none"
            }
          }
        ],
        outbounds: [
          {
            tag: "direct",
            protocol: "freedom"
          },
          {
            tag: "block",
            protocol: "blackhole"
          }
        ]
      }
    ' "${META_FILE}" >"${tmp}"

    if xray_installed; then
        test_log="$(mktemp)"
        if ! "$(xray_bin)" run -test -config="${tmp}" >"${test_log}" 2>&1; then
            err "配置校验失败，已取消写入。"
            tail -n 20 "${test_log}" 2>/dev/null || true
            rm -f "${test_log}"
            rm -f "${tmp}"
            return 1
        fi
        rm -f "${test_log}"
    fi

    install -m 644 "${tmp}" "${CONFIG_FILE}"
    rm -f "${tmp}"
}

restart_service() {
    local log

    if ! has_cmd systemctl; then
        warn "未检测到 systemctl，请手动重启 Xray。"
        return 0
    fi

    systemctl daemon-reload >/dev/null 2>&1 || true
    systemctl enable "${SERVICE_NAME}" >/dev/null 2>&1 || true
    log="$(mktemp)"

    if systemctl restart "${SERVICE_NAME}" >"${log}" 2>&1; then
        rm -f "${log}"
        return 0
    fi

    err "服务重启失败，最近日志如下："
    tail -n 20 "${log}" 2>/dev/null || true
    rm -f "${log}"
    return 1
}

quick_install() {
    need_root
    clear_screen

    ensure_dependencies
    install_xray_core
    init_files
    install_self
    show_install_paths
    restart_service || true

    printf '\n'
    ok "安装完成。"
    info "输入 enc 打开管理菜单。"
}

detect_server_ip() {
    local ip_addr
    ip_addr="$(ip -4 route get 1.1.1.1 2>/dev/null | awk '{for (i=1;i<=NF;i++) if ($i=="src") {print $(i+1); exit}}')"

    if [[ -z "${ip_addr}" ]]; then
        ip_addr="$(hostname -I 2>/dev/null | awk '{print $1}')"
    fi

    printf '%s\n' "${ip_addr:-0.0.0.0}"
}

validate_listen() {
    local value="$1"
    [[ -n "${value}" ]] || return 1
    [[ "${value}" != *" "* ]] || return 1
    [[ "${value}" != *"/"* ]] || return 1
    return 0
}

listen_available() {
    local value="$1"

    case "${value}" in
        0.0.0.0|::)
            return 0
            ;;
    esac

    if ! has_cmd ip; then
        return 0
    fi

    ip -o addr show 2>/dev/null | awk '{print $4}' | cut -d/ -f1 | grep -Fxq "${value}"
}

validate_port() {
    local port="$1"
    [[ "${port}" =~ ^[0-9]+$ ]] || return 1
    ((port >= 1 && port <= 65535)) || return 1
}

metadata_port_exists() {
    local port="$1"
    local skip_index="${2:--1}"

    jq -e --argjson port "${port}" --argjson skip "${skip_index}" '
      (.nodes // []) | to_entries | any(.key != $skip and .value.port == $port)
    ' "${META_FILE}" >/dev/null
}

port_in_use() {
    local port="$1"

    if has_cmd ss; then
        ss -tuln 2>/dev/null | grep -Eq "[:.]${port}[[:space:]]" && return 0
    fi

    return 1
}

prompt_listen() {
    local default_ip="$1"
    local input

    while true; do
        read -r -p "监听地址 [${default_ip}]: " input
        input="${input:-${default_ip}}"

        if validate_listen "${input}"; then
            if listen_available "${input}"; then
                printf '%s\n' "${input}"
                return 0
            fi

            err "监听地址必须是本机 IP，或填写 0.0.0.0 / ::。"
            continue
        fi

        err "监听地址不合法。"
    done
}

prompt_port() {
    local default_port="${1:-}"
    local skip_index="${2:--1}"
    local input

    while true; do
        if [[ -n "${default_port}" ]]; then
            read -r -p "监听端口 [${default_port}]: " input
            input="${input:-${default_port}}"
        else
            read -r -p "监听端口: " input
        fi

        if ! validate_port "${input}"; then
            err "端口必须是 1-65535 的数字。"
            continue
        fi

        if metadata_port_exists "${input}" "${skip_index}"; then
            err "该端口已存在于节点列表。"
            continue
        fi

        if [[ "${input}" != "${default_port}" ]] && port_in_use "${input}"; then
            warn "检测到端口可能已被占用，请换一个端口。"
            continue
        fi

        printf '%s\n' "${input}"
        return 0
    done
}

prompt_key_mode() {
    local current="${1:-mlkem768}"
    local default_choice="1"
    local input

    [[ "${current}" == "x25519" ]] && default_choice="2"

    while true; do
        printf '\n' >&2
        printf '%s\n' "请选择认证方式 [${default_choice}]:" >&2
        printf '%s\n' "  1. mlkem768" >&2
        printf '%s\n' "  2. x25519" >&2
        read -r -p "选择: " input
        input="${input:-${default_choice}}"

        case "${input}" in
            1) printf '%s\n' "mlkem768"; return 0 ;;
            2) printf '%s\n' "x25519"; return 0 ;;
            *) err "请输入 1 或 2。" ;;
        esac
    done
}

prompt_appearance() {
    local current="${1:-random}"
    local default_choice="3"
    local input

    case "${current}" in
        native) default_choice="1" ;;
        xorpub) default_choice="2" ;;
        random) default_choice="3" ;;
    esac

    while true; do
        printf '\n' >&2
        printf '%s\n' "请选择外观模式 [${default_choice}]:" >&2
        printf '%s\n' "  1. native" >&2
        printf '%s\n' "  2. xorpub" >&2
        printf '%s\n' "  3. random" >&2
        read -r -p "选择: " input
        input="${input:-${default_choice}}"

        case "${input}" in
            1) printf '%s\n' "native"; return 0 ;;
            2) printf '%s\n' "xorpub"; return 0 ;;
            3) printf '%s\n' "random"; return 0 ;;
            *) err "请输入 1、2 或 3。" ;;
        esac
    done
}

prompt_rtt() {
    local current="${1:-0rtt}"
    local default_choice="1"
    local input

    [[ "${current}" == "1rtt" ]] && default_choice="2"

    while true; do
        printf '\n' >&2
        printf '%s\n' "请选择 RTT 模式 [${default_choice}]:" >&2
        printf '%s\n' "  1. 0rtt" >&2
        printf '%s\n' "  2. 1rtt" >&2
        read -r -p "选择: " input
        input="${input:-${default_choice}}"

        case "${input}" in
            1) printf '%s\n' "0rtt"; return 0 ;;
            2) printf '%s\n' "1rtt"; return 0 ;;
            *) err "请输入 1 或 2。" ;;
        esac
    done
}

validate_ticket() {
    local ticket="$1"
    local min max

    if [[ "${ticket}" =~ ^[1-9][0-9]*s$ ]]; then
        return 0
    fi

    if [[ "${ticket}" =~ ^([1-9][0-9]*)-([1-9][0-9]*)s$ ]]; then
        min="${BASH_REMATCH[1]}"
        max="${BASH_REMATCH[2]}"
        ((min < max)) && return 0
    fi

    return 1
}

prompt_ticket() {
    local current="${1:-600s}"
    local input

    while true; do
        read -r -p "Ticket 时长 [${current}]: " input
        input="${input:-${current}}"

        if validate_ticket "${input}"; then
            printf '%s\n' "${input}"
            return 0
        fi

        err "格式不合法，例如：60s、600s、100-500s。"
    done
}

prompt_flow() {
    local current="${1:-xtls-rprx-vision}"
    local default_choice="1"
    local input

    [[ -z "${current}" ]] && default_choice="2"

    while true; do
        printf '\n' >&2
        printf '%s\n' "请选择 Flow [${default_choice}]:" >&2
        printf '%s\n' "  1. 开启 vision" >&2
        printf '%s\n' "  2. 关闭" >&2
        read -r -p "选择: " input
        input="${input:-${default_choice}}"

        case "${input}" in
            1) printf '%s\n' "xtls-rprx-vision"; return 0 ;;
            2) printf '%s\n' ""; return 0 ;;
            *) err "请输入 1 或 2。" ;;
        esac
    done
}

validate_log_level() {
    case "$1" in
        debug|info|warning|error|none) return 0 ;;
        *) return 1 ;;
    esac
}

prompt_log_level() {
    local current="${1:-error}"
    local input

    while true; do
        read -r -p "日志级别 [${current}]: " input
        input="${input:-${current}}"

        if validate_log_level "${input}"; then
            printf '%s\n' "${input}"
            return 0
        fi

        err "日志级别可选：debug / info / warning / error / none。"
    done
}

parse_labeled_value() {
    local labels="$1"
    local text="$2"
    local line key val key_norm label_norm

    while IFS= read -r line; do
        [[ "${line}" == *":"* ]] || continue
        key="${line%%:*}"
        val="${line#*:}"
        key_norm="$(printf '%s' "${key}" | tr '[:upper:]' '[:lower:]' | tr -cd '[:alnum:]')"

        IFS=',' read -r -a label_array <<<"${labels}"
        for label_norm in "${label_array[@]}"; do
            label_norm="$(printf '%s' "${label_norm}" | tr '[:upper:]' '[:lower:]' | tr -cd '[:alnum:]')"
            if [[ "${key_norm}" == "${label_norm}" || "${key_norm}" == "${label_norm}"* ]]; then
                val="${val#"${val%%[![:space:]]*}"}"
                val="${val%%[[:space:]]*}"
                printf '%s\n' "${val}"
                return 0
            fi
        done
    done <<<"${text}"

    return 1
}

generate_auth_pair() {
    local key_mode="$1"
    local output server_key client_key

    case "${key_mode}" in
        mlkem768)
            output="$("$(xray_bin)" mlkem768)"
            server_key="$(parse_labeled_value "seed" "${output}")"
            client_key="$(parse_labeled_value "client" "${output}")"
            ;;
        x25519)
            output="$("$(xray_bin)" x25519)"
            server_key="$(parse_labeled_value "privatekey,private" "${output}")"
            client_key="$(parse_labeled_value "password,publickey,public" "${output}")"
            ;;
        *)
            err "未知认证方式：${key_mode}"
            return 1
            ;;
    esac

    if [[ -z "${server_key:-}" || -z "${client_key:-}" ]]; then
        err "密钥生成失败。"
        printf '%s\n' "${output}"
        return 1
    fi

    printf '%s\t%s\n' "${server_key}" "${client_key}"
}

build_decryption() {
    local appearance="$1"
    local ticket="$2"
    local server_key="$3"
    printf 'mlkem768x25519plus.%s.%s.%s\n' "${appearance}" "${ticket}" "${server_key}"
}

build_encryption() {
    local appearance="$1"
    local rtt="$2"
    local client_key="$3"
    printf 'mlkem768x25519plus.%s.%s.%s\n' "${appearance}" "${rtt}" "${client_key}"
}

generate_uuid() {
    "$(xray_bin)" uuid 2>/dev/null || cat /proc/sys/kernel/random/uuid
}

apply_meta_update() {
    local tmp="$1"

    if install -m 600 "${tmp}" "${META_FILE}" && render_config; then
        return 0
    fi

    return 1
}

add_node() {
    require_installed || { pause; return; }
    ensure_meta_file
    clear_screen
    printf '%s\n' "${BOLD}添加节点${RESET}"
    printf '%s\n\n' "----------------------------------------"

    local default_ip listen port key_mode appearance rtt ticket flow log_level uuid key_pair
    local server_key client_key decryption encryption tmp
    default_ip="$(detect_server_ip)"

    listen="$(prompt_listen "${default_ip}")"
    port="$(prompt_port)"
    key_mode="$(prompt_key_mode "mlkem768")"
    appearance="$(prompt_appearance "random")"
    rtt="$(prompt_rtt "0rtt")"
    ticket="$(prompt_ticket "600s")"
    flow="$(prompt_flow "xtls-rprx-vision")"
    log_level="$(prompt_log_level "$(jq -r '.logLevel // "error"' "${META_FILE}")")"

    printf '\n%s\n' "正在添加节点..."

    uuid="$(generate_uuid)"
    key_pair="$(generate_auth_pair "${key_mode}")"
    server_key="${key_pair%%$'\t'*}"
    client_key="${key_pair#*$'\t'}"
    decryption="$(build_decryption "${appearance}" "${ticket}" "${server_key}")"
    encryption="$(build_encryption "${appearance}" "${rtt}" "${client_key}")"

    tmp="$(mktemp)"
    jq \
      --arg logLevel "${log_level}" \
      --arg id "${uuid}" \
      --arg listen "${listen}" \
      --argjson port "${port}" \
      --arg appearance "${appearance}" \
      --arg keyMode "${key_mode}" \
      --arg rtt "${rtt}" \
      --arg ticket "${ticket}" \
      --arg flow "${flow}" \
      --arg serverKey "${server_key}" \
      --arg clientKey "${client_key}" \
      --arg decryption "${decryption}" \
      --arg encryption "${encryption}" \
      --arg createdAt "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
      '.logLevel = $logLevel |
       .nodes += [{
         id: $id,
         listen: $listen,
         port: $port,
         appearance: $appearance,
         keyMode: $keyMode,
         rtt: $rtt,
         ticket: $ticket,
         flow: $flow,
         serverKey: $serverKey,
         clientKey: $clientKey,
         decryption: $decryption,
         encryption: $encryption,
         createdAt: $createdAt
       }]' "${META_FILE}" >"${tmp}"

    if apply_meta_update "${tmp}"; then
        rm -f "${tmp}"
        restart_service
        ok "添加完成。"
    else
        rm -f "${tmp}"
        err "添加失败。"
    fi

    pause
}

print_node_table() {
    if [[ "$(node_count)" -eq 0 ]]; then
        warn "暂无节点。"
        return 1
    fi

    jq -r '
      (.nodes // []) | to_entries[] | select(.value | type == "object") |
      [
        (.key + 1),
        .value.listen,
        .value.port,
        (.value.keyMode // "mlkem768"),
        .value.appearance,
        .value.rtt,
        .value.ticket,
        (if ((.value.flow // "") == "") then "关闭" else "vision" end)
      ] | @tsv
    ' "${META_FILE}" | while IFS=$'\t' read -r idx listen port key_mode appearance rtt ticket flow; do
        printf '[%s] %s:%s\n' "${idx}" "${listen}" "${port}"
        printf '    认证: %s | 外观: %s | RTT: %s | Ticket: %s | Flow: %s\n' "${key_mode}" "${appearance}" "${rtt}" "${ticket}" "${flow}"
    done
}

show_nodes() {
    require_installed || { pause; return; }
    ensure_meta_file
    clear_screen
    printf '%s\n' "${BOLD}节点列表${RESET}"
    printf '%s\n\n' "----------------------------------------"
    print_node_table || true
    pause
}

prompt_node_index() {
    local count input
    count="$(node_count)"

    if [[ "${count}" -eq 0 ]]; then
        warn "暂无节点。"
        return 1
    fi

    while true; do
        read -r -p "请输入序号 [返回]: " input
        [[ -z "${input}" ]] && return 1

        if [[ "${input}" =~ ^[0-9]+$ ]] && ((input >= 1 && input <= count)); then
            printf '%s\n' "$((input - 1))"
            return 0
        fi

        err "序号不合法。"
    done
}

delete_node() {
    require_installed || { pause; return; }
    ensure_meta_file
    clear_screen
    printf '%s\n' "${BOLD}删除节点${RESET}"
    printf '%s\n\n' "----------------------------------------"
    print_node_table || { pause; return; }
    printf '\n'

    local index tmp
    index="$(prompt_node_index)" || { pause; return; }
    tmp="$(mktemp)"

    jq --argjson idx "${index}" 'del(.nodes[$idx])' "${META_FILE}" >"${tmp}"

    if apply_meta_update "${tmp}"; then
        rm -f "${tmp}"
        restart_service
        ok "删除完成。"
    else
        rm -f "${tmp}"
        err "删除失败。"
    fi

    pause
}

modify_node() {
    require_installed || { pause; return; }
    ensure_meta_file
    clear_screen
    printf '%s\n' "${BOLD}修改节点${RESET}"
    printf '%s\n\n' "----------------------------------------"
    print_node_table || { pause; return; }
    printf '\n'

    local index current default_ip listen port key_mode appearance rtt ticket flow log_level
    local old_key_mode old_server_key old_client_key server_key client_key key_pair
    local decryption encryption tmp
    index="$(prompt_node_index)" || { pause; return; }

    current="$(jq -c --argjson idx "${index}" '.nodes[$idx]' "${META_FILE}")"
    default_ip="$(jq -r '.listen' <<<"${current}")"
    [[ -z "${default_ip}" || "${default_ip}" == "null" ]] && default_ip="$(detect_server_ip)"

    listen="$(prompt_listen "${default_ip}")"
    port="$(prompt_port "$(jq -r '.port' <<<"${current}")" "${index}")"
    key_mode="$(prompt_key_mode "$(jq -r '.keyMode // "mlkem768"' <<<"${current}")")"
    appearance="$(prompt_appearance "$(jq -r '.appearance' <<<"${current}")")"
    rtt="$(prompt_rtt "$(jq -r '.rtt' <<<"${current}")")"
    ticket="$(prompt_ticket "$(jq -r '.ticket' <<<"${current}")")"
    flow="$(prompt_flow "$(jq -r '.flow // ""' <<<"${current}")")"
    log_level="$(prompt_log_level "$(jq -r '.logLevel // "error"' "${META_FILE}")")"

    old_key_mode="$(jq -r '.keyMode // ""' <<<"${current}")"
    old_server_key="$(jq -r '.serverKey // ""' <<<"${current}")"
    old_client_key="$(jq -r '.clientKey // ""' <<<"${current}")"

    if [[ "${old_key_mode}" != "${key_mode}" || -z "${old_server_key}" || -z "${old_client_key}" ]]; then
        printf '\n%s\n' "正在生成 ${key_mode} 密钥..."
        key_pair="$(generate_auth_pair "${key_mode}")"
        server_key="${key_pair%%$'\t'*}"
        client_key="${key_pair#*$'\t'}"
    else
        server_key="${old_server_key}"
        client_key="${old_client_key}"
    fi

    decryption="$(build_decryption "${appearance}" "${ticket}" "${server_key}")"
    encryption="$(build_encryption "${appearance}" "${rtt}" "${client_key}")"

    tmp="$(mktemp)"
    jq \
      --argjson idx "${index}" \
      --arg logLevel "${log_level}" \
      --arg listen "${listen}" \
      --argjson port "${port}" \
      --arg appearance "${appearance}" \
      --arg keyMode "${key_mode}" \
      --arg rtt "${rtt}" \
      --arg ticket "${ticket}" \
      --arg flow "${flow}" \
      --arg serverKey "${server_key}" \
      --arg clientKey "${client_key}" \
      --arg decryption "${decryption}" \
      --arg encryption "${encryption}" \
      '.logLevel = $logLevel |
       .nodes[$idx] |= (
         .listen = $listen |
         .port = $port |
         .keyMode = $keyMode |
         .appearance = $appearance |
         .rtt = $rtt |
         .ticket = $ticket |
         .flow = $flow |
         .serverKey = $serverKey |
         .clientKey = $clientKey |
         .decryption = $decryption |
         .encryption = $encryption
       )' "${META_FILE}" >"${tmp}"

    if apply_meta_update "${tmp}"; then
        rm -f "${tmp}"
        restart_service
        ok "修改完成。"
    else
        rm -f "${tmp}"
        err "修改失败。"
    fi

    pause
}

urlencode() {
    jq -rn --arg value "$1" '$value | @uri'
}

link_host() {
    local listen="$1"

    case "${listen}" in
        0.0.0.0|::)
            listen="$(detect_server_ip)"
            ;;
    esac

    if [[ "${listen}" == *":"* && "${listen}" != \[*\] ]]; then
        printf '[%s]\n' "${listen}"
    else
        printf '%s\n' "${listen}"
    fi
}

build_vless_link() {
    local node="$1"
    local id host port encryption flow name query appearance rtt client_key

    id="$(jq -r '.id' <<<"${node}")"
    host="$(link_host "$(jq -r '.listen' <<<"${node}")")"
    port="$(jq -r '.port' <<<"${node}")"
    appearance="$(jq -r '.appearance // "random"' <<<"${node}")"
    rtt="$(jq -r '.rtt // "0rtt"' <<<"${node}")"
    client_key="$(jq -r '.clientKey // ""' <<<"${node}")"
    if [[ -n "${client_key}" ]]; then
        encryption="$(urlencode "mlkem768x25519plus.${appearance}.${rtt}.${client_key}")"
    else
        encryption="$(urlencode "$(jq -r '.encryption' <<<"${node}")")"
    fi
    flow="$(jq -r '.flow // ""' <<<"${node}")"
    name="$(urlencode "enc-${port}")"

    query="encryption=${encryption}&security=none&type=tcp&headerType=none"
    if [[ -n "${flow}" ]]; then
        query="${query}&flow=$(urlencode "${flow}")"
    fi

    printf 'vless://%s@%s:%s?%s#%s\n' "${id}" "${host}" "${port}" "${query}" "${name}"
}

show_links() {
    require_installed || { pause; return; }
    ensure_meta_file
    clear_screen
    printf '%s\n' "${BOLD}获取导入链接${RESET}"
    printf '%s\n\n' "----------------------------------------"
    print_node_table || { pause; return; }
    printf '\n'

    local count input node
    count="$(node_count)"
    read -r -p "请输入序号 [全部]: " input

    printf '\n'
    if [[ -z "${input}" ]]; then
        jq -c '(.nodes // [])[]' "${META_FILE}" | while IFS= read -r node; do
            build_vless_link "${node}"
        done
        pause
        return
    fi

    if [[ "${input}" =~ ^[0-9]+$ ]] && ((input >= 1 && input <= count)); then
        node="$(jq -c --argjson idx "$((input - 1))" '.nodes[$idx]' "${META_FILE}")"
        build_vless_link "${node}"
    else
        err "序号不合法。"
    fi

    pause
}

show_config_file() {
    require_installed || { pause; return; }
    ensure_meta_file
    clear_screen
    printf '%s\n' "${BOLD}配置文件${RESET}"
    printf '%s\n' "${CONFIG_FILE}"
    printf '%s\n\n' "----------------------------------------"

    if [[ -f "${CONFIG_FILE}" ]]; then
        cat "${CONFIG_FILE}"
    else
        err "配置文件不存在。"
    fi

    pause
}

restart_xray() {
    require_installed || { pause; return; }
    ensure_meta_file
    clear_screen
    printf '%s\n' "${BOLD}重启服务${RESET}"
    printf '%s\n\n' "----------------------------------------"

    if restart_service; then
        ok "重启完成。"
    else
        err "重启失败。"
    fi

    pause
}

uninstall_all() {
    clear_screen
    printf '%s\n' "${BOLD}卸载${RESET}"
    printf '%s\n\n' "----------------------------------------"
    local input
    warn "此操作会删除 Xray、enc 命令和配置文件。"
    read -r -p "按回车确认卸载，输入 n 取消: " input

    if [[ "${input}" =~ ^[Nn]$ ]]; then
        info "已取消。"
        pause
        return
    fi

    systemctl stop "${SERVICE_NAME}" >/dev/null 2>&1 || true
    systemctl disable "${SERVICE_NAME}" >/dev/null 2>&1 || true

    rm -f /etc/systemd/system/xray.service
    rm -f /etc/systemd/system/xray@.service
    rm -rf /etc/systemd/system/xray.service.d
    rm -rf /etc/systemd/system/xray@.service.d
    rm -f /usr/local/bin/xray
    rm -rf /usr/local/share/xray
    rm -rf /var/log/xray
    rm -f "${BIN_PATH}"
    rm -rf "${CONFIG_DIR}"
    systemctl daemon-reload >/dev/null 2>&1 || true

    ok "卸载完成。"
    exit 0
}

show_main_menu() {
    clear_screen
    printf '%s\n' "${BOLD}       VLESS Encryption 管理脚本${RESET}"
    printf '%s\n' "========================================"
    printf '\n'
    printf '服务状态：%s\n' "$(service_status_text)"
    printf '安装状态：%s\n' "$(install_status_text)"
    printf '节点数量：%s\n' "$(node_count)"
    printf '\n'
    printf '%s\n' "----------------------------------------"
    printf '%s\n' "  1. 安装"
    printf '%s\n' "  2. 添加节点"
    printf '%s\n' "  3. 修改节点"
    printf '%s\n' "  4. 删除节点"
    printf '%s\n' "  5. 查看节点列表"
    printf '%s\n' "  6. 获取导入链接"
    printf '%s\n' "  7. 查看配置文件"
    printf '%s\n' "  8. 重启服务"
    printf '%s\n' "  9. 卸载"
    printf '%s\n' "  0. 退出"
    printf '%s\n' "----------------------------------------"
    printf '\n'
}

main_menu() {
    need_root
    has_cmd jq && ensure_meta_file

    while true; do
        show_main_menu
        read -r -p "请输入选项 [0-9]: " choice

        case "${choice}" in
            1) quick_install; pause ;;
            2) add_node ;;
            3) modify_node ;;
            4) delete_node ;;
            5) show_nodes ;;
            6) show_links ;;
            7) show_config_file ;;
            8) restart_xray ;;
            9) uninstall_all ;;
            0) exit 0 ;;
            *) err "无效选项，请重新输入。"; pause ;;
        esac
    done
}

running_from_process_substitution() {
    [[ "${BASH_SOURCE[0]}" == /dev/fd/* || "${BASH_SOURCE[0]}" == /proc/*/fd/* ]]
}

case "${1:-}" in
    install|--install)
        quick_install
        ;;
    menu|--menu)
        main_menu
        ;;
    *)
        if running_from_process_substitution; then
            quick_install
        else
            main_menu
        fi
        ;;
esac
