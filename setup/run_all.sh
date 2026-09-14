#!/usr/bin/env bash
# =============================================================================
# run_all.sh — 計測協力マシン用の一括実行スクリプト
#
# 依存導入 → plasma-bench の clone → ネイティブビルド → 環境情報採取 →
# 動作確認 → 本計測 → 結果の tar.gz 化 までを1本で行う。
#
# 協力者が打つコマンド（2つだけ）:
#   git clone https://github.com/t21cs019/plasma-workspace.git
#   bash plasma-workspace/setup/run_all.sh
#
# 途中で失敗しても、同じコマンドを再実行すれば続きから再開する
# （ビルドは SKIP 判定、計測は plan run が missing/partial のみを拾う）。
# run_all.sh 自身は再開のための状態を持たない。
#
# 調整用の環境変数（計測を依頼する側が事前に書き換える想定）:
#   SIZES_TILEQR        tileqr（細かい刻み）の行列サイズ  既定 "1024,2048,4096"
#   SIZES_TILEQR_COARSE tileqr（粗い刻み）の行列サイズ    既定 "8192"
#   SIZES_SSRFB          ssrfb の MAT_SIZE                 既定 "1024,2048,4096,8192"
#   NB_RANGE              nb の範囲 min-max                 既定 "32-512"
#   STEP                  SIZES_TILEQR / SIZES_SSRFB の nb/ib 刻み  既定 4
#   STEP_COARSE           SIZES_TILEQR_COARSE の nb/ib 刻み         既定 8
#   TRIALS                計測回数                          既定 5
#   N_IT                  ssrfb の反復回数                  既定 50
#   SKIP_APT=1     依存導入（bootstrap_home.sh）を飛ばす（共有サーバ等）
#   NO_TMUX=1      tmux への自動移動をしない
#   SMOKE_ONLY=1   動作確認だけして終了（依頼前の下見用）
# =============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WS_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
PARENT_DIR="$(cd "${WS_DIR}/.." && pwd)"
BENCH_DIR="${PARENT_DIR}/plasma-bench"
BENCH_REPO="${BENCH_REPO:-https://github.com/t21cs019/plasma-bench.git}"

HOST="$(hostname -s)"
TS="$(date +%Y%m%d_%H%M%S)"

# --- 計測プラン（依頼側が調整する）-------------------------------------------
SIZES_TILEQR="${SIZES_TILEQR:-1024,2048,4096}"
SIZES_TILEQR_COARSE="${SIZES_TILEQR_COARSE:-8192}"
SIZES_SSRFB="${SIZES_SSRFB:-1024,2048,4096,8192}"
NB_RANGE="${NB_RANGE:-32-512}"
STEP="${STEP:-4}"
STEP_COARSE="${STEP_COARSE:-8}"
TRIALS="${TRIALS:-5}"
N_IT="${N_IT:-50}"

log()  { echo -e "\n\033[1;36m>>> $*\033[0m"; }
warn() { echo -e "\033[1;33m[WARN] $*\033[0m"; }
die()  { echo -e "\033[1;31m[ERROR] $*\033[0m" >&2; exit 1; }

# =============================================================================
# 0. tmux セッション内へ移動（長時間実行を端末クローズから守る）
# =============================================================================
if [ -z "${TMUX:-}" ] && [ "${NO_TMUX:-0}" != "1" ] && [ "${SMOKE_ONLY:-0}" != "1" ] \
    && command -v tmux &>/dev/null; then
    echo "tmux セッション 'plasma' の中で実行します。"
    echo "  離脱: Ctrl-b を押してから d   /   復帰: tmux attach -t plasma"
    sleep 2
    exec tmux new-session -s "plasma" \
        "bash '${BASH_SOURCE[0]}'; echo; echo '[run_all] 終了しました。exit で閉じます。'; exec bash"
fi
# tmux が未導入の場合はこの先の依存導入（bootstrap_home.sh）で入るので、
# 次回実行から有効になる。

echo "======================================================"
echo " PLASMA 計測環境 一括セットアップ + 計測"
echo "   host      : ${HOST}"
echo "   workspace : ${WS_DIR}"
echo "   bench     : ${BENCH_DIR}"
echo "======================================================"

# =============================================================================
# 1. ビルド依存の導入（bootstrap_home.sh に委譲。sudo）
# =============================================================================
if [ "${SKIP_APT:-0}" = "1" ]; then
    log "[1/7] 依存導入はスキップしました（SKIP_APT=1）"
else
    log "[1/7] ビルド依存の導入（sudo のパスワードを聞かれます）"
    ASSUME_YES=1 INSTALL_TAILSCALE=0 bash "${SCRIPT_DIR}/bootstrap_home.sh"
fi

# =============================================================================
# 2. 計測リポジトリ plasma-bench を隣に配置
# =============================================================================
log "[2/7] plasma-bench の取得"
if [ -d "${BENCH_DIR}/.git" ]; then
    echo "既存のリポジトリを更新します: ${BENCH_DIR}"
    git -C "${BENCH_DIR}" pull --ff-only || warn "git pull をスキップしました（ローカル変更あり、またはネットワーク不通）"
else
    git clone "${BENCH_REPO}" "${BENCH_DIR}"
fi

# =============================================================================
# 3. ネイティブ環境のビルド（OpenBLAS → PLASMA → NoFlush）
# =============================================================================
log "[3/7] ネイティブ環境のビルド（初回は 20〜40 分かかります）"
bash "${SCRIPT_DIR}/install.sh"

log "ビルド結果の確認"
bash "${SCRIPT_DIR}/check.sh"

# ここで環境変数（PLASMA_TEST / NOFLUSH_PATH / LD_LIBRARY_PATH）を読み込む
# shellcheck source=/dev/null
source "${SCRIPT_DIR}/config.sh"

[ -x "${PLASMA_TEST}" ]  || die "plasmatest が見つかりません: ${PLASMA_TEST}"
[ -x "${NOFLUSH_PATH}" ] || die "NoFlush が見つかりません: ${NOFLUSH_PATH}"

cd "${BENCH_DIR}"
export PYTHONPATH="${BENCH_DIR}/src${PYTHONPATH:+:${PYTHONPATH}}"

# =============================================================================
# 4. 環境情報の採取（後から解析条件を復元するため）
# =============================================================================
log "[4/7] マシン環境情報の採取"
ENV_DIR="${BENCH_DIR}/results/env"
mkdir -p "${ENV_DIR}"
ENV_FILE="${ENV_DIR}/${HOST}_env_${TS}.txt"
{
    echo "# collected: $(date -Iseconds)"
    echo "# host: ${HOST}"
    echo
    echo "===== lscpu ====="                ; lscpu 2>/dev/null || true
    echo
    echo "===== cache ====="                ; lscpu -C 2>/dev/null || true
    echo
    echo "===== meminfo (head) ====="        ; head -5 /proc/meminfo 2>/dev/null || true
    echo
    echo "===== numactl -H ====="            ; numactl -H 2>/dev/null || echo "(numactl なし)"
    echo
    echo "===== compilers ====="
    gcc --version 2>/dev/null | head -1 || true
    gfortran --version 2>/dev/null | head -1 || true
    cmake --version 2>/dev/null | head -1 || true
    echo
    echo "===== OpenBLAS config ====="
    cat "${OPENBLAS_INSTALL}/include/openblas_config.h" 2>/dev/null \
        | grep -E "OPENBLAS_(VERSION|CORE|NUM_CORES|__|CHAR_CORENAME)" || true
    echo
    echo "===== CPU governor / turbo ====="
    cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor 2>/dev/null || echo "(不明)"
    cat /sys/devices/system/cpu/intel_pstate/no_turbo 2>/dev/null \
        | sed 's/^/intel_pstate no_turbo=/' || true
    echo
    echo "===== git revisions ====="
    echo "plasma-workspace: $(git -C "${WS_DIR}" rev-parse --short HEAD 2>/dev/null || echo '?')"
    echo "plasma-bench    : $(git -C "${BENCH_DIR}" rev-parse --short HEAD 2>/dev/null || echo '?')"
} > "${ENV_FILE}" 2>&1
echo "[OK] ${ENV_FILE}"

# =============================================================================
# 5. 動作確認（1点だけ計測して、数十時間後ではなく1分で失敗を検出する）
# =============================================================================
log "[5/7] 動作確認（1点スモークテスト）"
SMOKE_DIR="${BENCH_DIR}/results/smoke"
mkdir -p "${SMOKE_DIR}"
SMOKE_HELP="失敗した場合は、この出力を依頼者に送ってください。"

# bench は --output に追記するため、再実行時に前回の結果を読んでしまわないよう
# 毎回まっさらな状態から書き出す。
rm -f "${SMOKE_DIR}/smoke_tileqr.csv" "${SMOKE_DIR}/smoke_ssrfb.csv"

python3 -m plasma_perf bench tileqr \
    --size 1024 --nb-min 128 --nb-max 128 --ib-min 32 --ib-max 32 \
    --trials 1 --output "${SMOKE_DIR}/smoke_tileqr.csv" \
    || die "tileqr の動作確認に失敗しました。${SMOKE_HELP}"

python3 -m plasma_perf bench ssrfb \
    --size 2048 --n-it 5 --nb-min 128 --nb-max 128 --ib-min 32 --ib-max 32 \
    --trials 1 --output "${SMOKE_DIR}/smoke_ssrfb.csv" \
    || die "ssrfb の動作確認に失敗しました。${SMOKE_HELP}"

# GFlops が 0 のままなら「起動はしたが計測できていない」状態なので止める
# （tileqr の欠測規約は GFlops=0.0 のため、終了コードだけでは検出できない）
if awk -F, 'NR==2 && ($NF+0)<=0 {exit 1}' "${SMOKE_DIR}/smoke_tileqr.csv"; then
    echo "[OK] tileqr: $(sed -n 2p "${SMOKE_DIR}/smoke_tileqr.csv")"
else
    die "tileqr が GFlops を返しませんでした（欠測）。${SMOKE_HELP}"
fi
echo "[OK] ssrfb : $(sed -n 2p "${SMOKE_DIR}/smoke_ssrfb.csv")"

if [ "${SMOKE_ONLY:-0}" = "1" ]; then
    log "SMOKE_ONLY=1 のため、ここで終了します。"
    exit 0
fi

# =============================================================================
# 6. 本計測（plan に登録 → 未計測分を実行）
# =============================================================================
log "[6/7] 計測プランの登録（軽い→重いの順で登録）"

# ssrfb: MAT_SIZE 4サイズ。threads=1 固定
python3 -m plasma_perf plan add ssrfb \
    --sizes "${SIZES_SSRFB}" --threads 1 --n-it "${N_IT}" \
    --nb "${NB_RANGE}" --ib-min 8 --step "${STEP}" --trials "${TRIALS}"

# tileqr: 細かい刻み（途中で止まってもこちらのデータは揃っている状態にする）
python3 -m plasma_perf plan add tileqr \
    --sizes "${SIZES_TILEQR}" --threads "$(nproc)" \
    --nb "${NB_RANGE}" --ib-min 8 --step "${STEP}" --trials "${TRIALS}"

# tileqr: 粗い刻み（大きいサイズは step を広げて点数を絞る）
python3 -m plasma_perf plan add tileqr \
    --sizes "${SIZES_TILEQR_COARSE}" --threads "$(nproc)" \
    --nb "${NB_RANGE}" --ib-min 8 --step "${STEP_COARSE}" --trials "${TRIALS}"

python3 -m plasma_perf plan scan

log "計測対象の確認（dry-run）"
python3 -m plasma_perf plan run --dry-run

# メモリ不足の事前警告（size=8192 は plasmatest が参照行列も確保するため）
MEM_GB="$(awk '/MemTotal/ {printf "%.0f", $2/1024/1024}' /proc/meminfo 2>/dev/null || echo 0)"
if [ "${MEM_GB}" -lt 12 ] 2>/dev/null \
    && [[ ",${SIZES_TILEQR},${SIZES_TILEQR_COARSE}," == *",8192,"* ]]; then
    warn "搭載メモリ ${MEM_GB}GB で size=8192 はスワップの危険があります（中断はしません）。"
fi

echo
echo "======================================================"
echo " 本計測を開始します。"
echo "   所要時間の目安: 合計およそ65時間（連続2〜3日）"
echo "   計測中はこの PC を使わないでください"
echo "   （他の負荷が trials の中央値集計の前提を壊します）"
echo "   中断は Ctrl-C でよく、同じコマンドで再実行すれば続きから再開します。"
echo "======================================================"
echo "  進捗ログ: ${BENCH_DIR}/logs/"
echo

python3 -m plasma_perf plan run --throttle-check

python3 -m plasma_perf plan scan

# =============================================================================
# 7. 結果を1ファイルにまとめる
# =============================================================================
log "[7/7] 結果の梱包"
ARCHIVE="${HOME}/plasma_results_${HOST}_${TS}.tar.gz"
tar czf "${ARCHIVE}" \
    -C "${BENCH_DIR}" \
    results \
    logs \
    plan 2>/dev/null || tar czf "${ARCHIVE}" -C "${BENCH_DIR}" results logs

echo
echo "======================================================"
echo " すべて完了しました。"
echo
echo "  このファイルを依頼者に送ってください:"
echo "    ${ARCHIVE}"
echo "    （サイズ: $(du -h "${ARCHIVE}" | cut -f1)）"
echo
if grep -rqi "throttl" "${BENCH_DIR}/results/benchmark/" 2>/dev/null; then
    echo "  ※ サーマルスロットリングの記録があります。一緒に伝えてください。"
fi
echo "======================================================"
