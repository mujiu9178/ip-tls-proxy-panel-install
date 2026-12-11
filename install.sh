#!/usr/bin/env bash
set -euo pipefail

install_dir=/opt/ip-tls-proxy-panel
release_version=v0.1.0
distribution=https://github.com/mujiu9178/ip-tls-proxy-panel-install
public_installer=https://raw.githubusercontent.com/mujiu9178/ip-tls-proxy-panel-install/main/install.sh
release_override='# IP TLS Proxy release installer'

die() {
    printf '%s\n' "$*" >&2
    exit 1
}

download_and_install() (
    IFS= read -r token <&3 || die '无法读取 GitHub 令牌。'
    exec 3<&-
    [[ $token =~ ^[[:alnum:]_]+$ ]] || die 'GitHub 令牌格式无效。'

    umask 077
    source_dir=$(mktemp -d)
    trap 'rm -rf -- "$source_dir"' EXIT
    printf 'Authorization: Bearer %s\n' "$token" |
        curl -qfsSL -H @- --proto '=https' --proto-redir '=https' --retry 3 \
            https://api.github.com/repos/mujiu9178/ip-tls-proxy-panel/tarball/main \
            -o "$source_dir/source.tar.gz"
    unset token
    tar -xzf "$source_dir/source.tar.gz" -C "$source_dir" --strip-components=1
    bash "$source_dir/install.sh"
)

sudo_public_install() (
    umask 077
    script=$(mktemp)
    trap 'rm -f -- "$script"' EXIT
    curl -qfsSL --proto '=https' --proto-redir '=https' --retry 3 "$public_installer" -o "$script"
    sudo -- bash "$script" --release
)

docker_plugins_ready() {
    docker compose version --short >/dev/null 2>&1 || return 1
    [[ $install_mode == release ]] || docker buildx version >/dev/null 2>&1
}

install_dependencies() {
    local -a packages=()

    if ! python3 -c 'import sys; sys.exit(sys.version_info < (3, 9))' 2>/dev/null; then
        packages+=(python3)
    fi

    if ! docker_plugins_ready; then
        if command -v docker >/dev/null &&
            [[ $(dpkg-query -W -f='${db:Status-Status}' docker.io 2>/dev/null) != installed ]]; then
            die '请为现有 Docker 安装所需的 Compose v2 插件。源码安装还需要 Buildx。'
        fi
        . /etc/os-release
        case "${ID:-}:${VERSION_ID:-}" in
            debian:13) packages+=(docker.io docker-cli docker-compose) ;;
            ubuntu:24.04|ubuntu:26.04) packages+=(docker.io docker-compose-v2) ;;
            *)
                die '此系统请先安装 Docker Engine 和 Compose v2。源码安装还需要 Buildx。'
                ;;
        esac
        if [[ $install_mode == source ]]; then
            packages+=(docker-buildx)
        fi
    fi

    if (("${#packages[@]}" > 0)); then
        command -v apt-get >/dev/null || die '请先安装 Python 3.9 或更高版本。'
        apt-get -q update
        DEBIAN_FRONTEND=noninteractive apt-get -yq install --no-install-recommends "${packages[@]}"
    fi
}

install_release() (
    image="ip-tls-proxy-panel-gateway:$release_version"
    override_file="$install_dir/compose.override.yaml"
    if [[ -e $override_file ]] && ! grep -Fxq "$release_override" "$override_file"; then
        die "请先将自定义 Compose 覆盖配置移出 $override_file。"
    fi

    umask 077
    work=$(mktemp -d /var/tmp/ip-tls-proxy-panel.XXXXXX)
    container=
    trap 'if [[ -n $container ]]; then docker rm "$container" >/dev/null; fi; rm -rf -- "$work"' EXIT
    if ! docker image inspect "$image" >/dev/null 2>&1; then
        cd "$work"
        asset="gateway-linux-$architecture.tar.gz"
        release_url="$distribution/releases/download/$release_version"
        curl -qfsSL --proto '=https' --proto-redir '=https' --retry 3 "$release_url/$asset.sha256" -o "$asset.sha256"
        curl -qfL --proto '=https' --proto-redir '=https' --retry 3 "$release_url/$asset" -o "$asset"
        sha256sum -c "$asset.sha256"
        docker load -i "$asset"
        rm -- "$asset"
    fi

    container=$(docker create "$image")
    for file in .env.example compose.yaml setup.py; do
        docker cp "$container:/app/$file" "$work/$file"
    done
    for file in __init__.py settings.py; do
        docker cp "$container:/app/panel/$file" "$work/$file"
    done
    mkdir -p -- "$install_dir/panel"
    install -m 0644 -- "$work"/{.env.example,compose.yaml,setup.py} "$install_dir/"
    install -m 0644 -- "$work"/{__init__.py,settings.py} "$install_dir/panel/"
    printf '%s\nservices:\n  gateway:\n    image: %s\n    build: !reset null\n    pull_policy: never\n' \
        "$release_override" "$image" > "$work/compose.override.yaml"
    install -m 0644 -- "$work/compose.override.yaml" "$override_file"
)

install_source() {
    local override_file="$install_dir/compose.override.yaml"
    if [[ -f $override_file ]] && grep -Fxq "$release_override" "$override_file"; then
        rm -- "$override_file"
    fi
    install -m 0644 -- "$source_dir"/{.env.example,compose.yaml,Dockerfile,.dockerignore,requirements.txt,setup.py} "$install_dir/"
    mkdir -p -- "$install_dir/panel"
    cp -R -- "$source_dir/panel/." "$install_dir/panel/"
}

main() {
    [[ $(uname -s) == Linux ]] || die '请在 Linux 服务器上运行安装指令。'
    case "$(uname -m)" in
        x86_64) architecture=amd64 ;;
        aarch64) architecture=arm64 ;;
        *) die '安装器支持 x86_64 和 ARM64。' ;;
    esac

    if [[ ${1:-} == --github ]]; then
        download_and_install
        exit
    fi
    source_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
    install_mode=source
    if [[ ${1:-} == --release || ! -f $source_dir/setup.py ]]; then
        install_mode=release
    fi

    if ((EUID != 0)); then
        command -v sudo >/dev/null || die '请通过 root 登录后重新运行安装指令。'
        if [[ $install_mode == release ]]; then
            sudo_public_install
            exit
        fi
        exec sudo -- bash "$source_dir/install.sh"
    fi

    exec 3</dev/tty || die '请在交互式 SSH 终端运行安装指令。'
    exec 9>/run/lock/ip-tls-proxy-panel.install
    flock -n 9 || die '另一个安装进程正在运行。'

    if [[ -e $install_dir && ! -f $install_dir/.managed-install ]]; then
        die "目录 $install_dir 已存在。已有部署请从原目录更新。"
    fi

    install_dependencies
    python3 -c 'import sys; sys.exit(sys.version_info < (3, 9))' ||
        die '请先安装 Python 3.9 或更高版本。'
    docker_plugins_ready || die '请检查 Compose v2 插件。源码安装还需要 Buildx。'

    # 始终在当前服务器启动容器，避免使用调用者配置的远程 Docker。
    unset DOCKER_CONTEXT COMPOSE_FILE
    export DOCKER_HOST=unix:///var/run/docker.sock
    export COMPOSE_PROJECT_NAME=ip-tls-proxy-panel
    if ! docker info >/dev/null 2>&1; then
        systemctl enable --now docker.service
        docker info >/dev/null || die '无法连接本地 Docker Engine。'
    fi

    if [[ ! -f $install_dir/.managed-install ]]; then
        if docker volume inspect ip-tls-proxy-panel_gateway-data >/dev/null 2>&1; then
            die '发现已有 Compose 数据卷。请从原部署目录更新，以保留原配置。'
        fi
        install -d -m 0750 -- "$install_dir"
        touch -- "$install_dir/.managed-install"
    fi

    printf '部署目录  %s\n' "$install_dir"
    if [[ $install_mode == release ]]; then
        install_release
        python3 "$install_dir/setup.py" --prebuilt <&3
    else
        install_source
        python3 "$install_dir/setup.py" <&3
    fi
}

main "$@"
