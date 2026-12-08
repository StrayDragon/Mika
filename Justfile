# Mika 本机构建入口:just debug / just release(也可 just apk debug / just apk release)
#
# 两个变体产物都已签名、可直接安装:
#   debug   = 调试包(调试签名)
#   release = 上游的 perf 构建型:正式配置(initWith release、不可调试)+ 调试签名,不改动项目构建文件
# 构建后自动用 apksigner 验签,签名无效则报错退出。
#
# 环境变量(均可省略):
#   MIKA_JAVA_HOME  JDK 17 路径,默认自动探测 /usr/lib/jvm/java-17-openjdk(Arch)
#   MIKA_PROXY      网络阻塞时的本地代理,默认 http://127.0.0.1:20171;端口没开就直连

default:
    @just --list

# 编译并验签:just apk debug / just apk release
[private]
apk variant="debug":
    #!/usr/bin/env bash
    set -euo pipefail

    # JDK 17:Gradle 8.11 的 daemon 上限 JDK 23,项目 jvmToolchain(17) 也要求 17
    export JAVA_HOME="${MIKA_JAVA_HOME:-}"
    if [ -z "$JAVA_HOME" ] && [ -d /usr/lib/jvm/java-17-openjdk ]; then
        export JAVA_HOME=/usr/lib/jvm/java-17-openjdk
    fi
    if [ -z "$JAVA_HOME" ] || [ ! -x "$JAVA_HOME/bin/java" ]; then
        echo "!! 找不到可用的 JDK 17:" >&2
        echo "   sudo pacman -S jdk17-openjdk,或设 MIKA_JAVA_HOME 指向 JDK 17" >&2
        exit 2
    fi

    # 代理自动探测:端口通才启用;JVM 不读 HTTPS_PROXY,gradle 还要额外传 -D 系统属性
    proxy="${MIKA_PROXY:-${HTTPS_PROXY:-http://127.0.0.1:20171}}"
    host="${proxy#http://}"; host="${host#https://}"
    port="${host##*:}";   host="${host%%:*}"
    gradle_proxy_args=()
    if timeout 1 bash -c "exec 3<>/dev/tcp/$host/$port" 2>/dev/null; then
        export HTTP_PROXY="$proxy" HTTPS_PROXY="$proxy" http_proxy="$proxy" https_proxy="$proxy"
        export GRADLE_OPTS="${GRADLE_OPTS:-} -Dhttp.proxyHost=$host -Dhttp.proxyPort=$port -Dhttps.proxyHost=$host -Dhttps.proxyPort=$port"
        gradle_proxy_args=(-Dhttp.proxyHost="$host" -Dhttp.proxyPort="$port" -Dhttps.proxyHost="$host" -Dhttps.proxyPort="$port")
        echo ">> 本地代理已启用: $proxy"
    else
        echo ">> 本地代理 $proxy 未监听,直连"
    fi

    # release 映射到上游 perf 构建型(正式配置+调试签名);上游 0.1.33 起 perf/release 按架构拆分,
    # 产物为 app-universal-perf.apk(全架构)与 app-arm64-v8a-perf.apk(小包,主流手机用这个);debug 仍是单包
    case "{{variant}}" in
        debug)
            task=":app:assembleDebug"; out="app/build/outputs/apk/debug" ;;
        release)
            task=":app:assemblePerf";  out="app/build/outputs/apk/perf" ;;
        *)
            echo "!! 未知变体 '{{variant}}'(可用: debug | release)" >&2; exit 2 ;;
    esac
    echo ">> JAVA_HOME=$JAVA_HOME"
    echo ">> gradlew $task"
    ./gradlew "${gradle_proxy_args[@]}" "$task"

    # 验签:保证产物已签名、可安装(找 build-tools 里最新版的 apksigner)
    apksigner="$(ls -1 /opt/android-sdk/build-tools/*/apksigner 2>/dev/null | sort -V | tail -1 || true)"
    shopt -s nullglob
    apks=("$out"/*.apk)
    if [ ${#apks[@]} -eq 0 ]; then
        echo "!! 构建成功但没找到产物 APK($out)" >&2
        exit 1
    fi
    for apk in "${apks[@]}"; do
        echo
        echo ">> 产物: $apk"
        ls -lh "$apk"
        if [ -n "$apksigner" ]; then
            if certs="$("$apksigner" verify --print-certs "$apk" 2>&1)"; then
                echo ">> 签名有效:"
                echo "$certs" | grep -E "certificate DN" | head -2 || true
            else
                echo "!! 签名校验失败,产物不可安装:" >&2
                echo "$certs" >&2
                exit 1
            fi
        else
            echo ">> 警告: 未找到 apksigner,跳过验签(build-tools 里一般自带)" >&2
        fi
    done


debug: (apk "debug")

release: (apk "release")

