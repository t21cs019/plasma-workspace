# 指示書: 計測協力マシン向け一括実行スクリプトの整備

## 背景

友人の PC（Intel Core i5-9600 / 6C6T / SMT無し）でベンチマークデータを取得してもらう。
協力者は本プロジェクトに詳しくないため、**打つコマンドを2つに収める**ことが目的。

```bash
git clone https://github.com/t21cs019/plasma-workspace.git
bash plasma-workspace/setup/run_all.sh
```

対象リポジトリは2つ。隣り合わせに clone して使う構成は維持する。

- `plasma-workspace` … ネイティブ環境ビルド（今回の主な変更先）
- `plasma-bench` … Python の計測・チューニング（README のみ変更）

Tailscale は使わない。結果は tar.gz にまとめて手渡しする。

---

## タスク1: `config.sh` に `LD_LIBRARY_PATH` を追加

**ファイル**: `plasma-workspace/setup/config.sh`

### 問題

`install_plasma.sh` は `LD_LIBRARY_PATH` を「`~/.bashrc` への追記」と「自プロセス内での export」の
2箇所でしか設定していない。そのため次の2ケースで `plasmatest` が
`error while loading shared libraries: libplasma.so` で起動に失敗する。

1. `install.sh` は `bash install_plasma.sh` と子プロセスで呼ぶため、export が親に伝播しない
2. `run_campaign.sh` は `tmux new-session ... "bash -c ..."` と**非対話シェル**を起動するため
   `~/.bashrc` が読まれない

現状動いているのは、対話ログインシェルで `.bashrc` が適用済みの環境を tmux が継承しているため。
一括スクリプトでは成立しない。

### 対応

`config.sh` の「ビルド設定」セクションの直前あたり、`PLASMA_TEST` / `NOFLUSH_PATH` の
定義より後に以下を追加する。

```bash
# --- 実行時ライブラリパス ------------------------------------------------------
# plasmatest / NoFlush が libplasma.so / libopenblas.so を解決するのに必要。
# install_plasma.sh は ~/.bashrc にも追記するが、非対話シェル（tmux の bash -c 等）
# では .bashrc が読まれないため、config.sh を source した時点で必ず通るようにする。
export LD_LIBRARY_PATH="${OPENBLAS_INSTALL}/lib:${PLASMA_INSTALL}/lib${LD_LIBRARY_PATH:+:${LD_LIBRARY_PATH}}"
```

重複追加を避けたいが、`config.sh` は複数回 source されうる。上の書き方なら重複しても
探索順が変わるだけで害はないので、冪等化のための追加ロジックは書かないこと。

---

## タスク2: README のリポジトリ名を `plasma-bench` に統一

**ファイル**: `plasma-workspace/README.md`、`plasma-bench/README.md`

### 問題

両方の README が旧名 `plasma-perf` のまま書かれている。実体のリポジトリ名は `plasma-bench`。
README どおりに `git clone https://github.com/t21cs019/plasma-perf.git` を実行すると失敗する。

### 対応

以下をすべて `plasma-bench` に置換する。

- clone URL: `.../plasma-perf.git` → `.../plasma-bench.git`
- ディレクトリ構成図・パス表記の `plasma-perf/` → `plasma-bench/`
- 本文中でリポジトリを指す `plasma-perf` という呼称
- `plasma-bench/README.md` の見出し `# plasma-perf` → `# plasma-bench`

### 置換してはいけないもの

- **Python パッケージ名 `plasma_perf`**（`src/plasma_perf/`、`python -m plasma_perf ...`、
  `PYTHONPATH=src`）はそのまま。リポジトリ名とパッケージ名は別物。
  README 内のコマンド例に出てくる `python3 -m plasma_perf bench tileqr` 等は変更しない。
- `install_plasma.sh` 内の `.bashrc` マーカー `# plasma-bench: library paths` は既に
  `plasma-bench` なので変更不要。

置換後、`grep -rn "plasma-perf" --include="*.md" --include="*.sh"` で残りが無いことを確認する。
`plasma_perf`（アンダースコア）がヒットしないよう、ハイフン付きで検索すること。

---

## タスク3: `bootstrap_home.sh` の依存リストに `tmux` を追加

**ファイル**: `plasma-workspace/setup/bootstrap_home.sh`

### 問題

`run_campaign.sh` は tmux が無いとエラー終了するが、`bootstrap_home.sh` の apt リストに
tmux が入っていない。今回の `run_all.sh` も長時間実行を tmux で保護する。

### 対応

`sudo apt-get install -y` のパッケージリストに `tmux` を追加する（`numactl` の後ろでよい）。

対話プロンプト（`read -r -p "このマシンは自分専用の家庭マシンですか？..."`）については
**スクリプト本体を変更しない**。既存の `ASSUME_YES=1` / `INSTALL_TAILSCALE=0` 環境変数で
回避できるため、タスク4の `run_all.sh` 側から

```bash
ASSUME_YES=1 INSTALL_TAILSCALE=0 bash "${SCRIPT_DIR}/bootstrap_home.sh"
```

と呼ぶ形にする。apt のパッケージリストを2箇所に持たないことが目的。

---

## タスク4: `run_all.sh` の新規作成

**ファイル**: `plasma-workspace/setup/run_all.sh`（新規）

協力者が1コマンドで「環境構築から計測、結果の梱包まで」を完了できるようにする。

### 処理フロー

| # | 処理 | 補足 |
|---|---|---|
| 0 | tmux セッションへ自動移動 | `TMUX` 未設定かつ tmux が存在する場合に `exec tmux new-session`。`NO_TMUX=1` で無効化 |
| 1 | 依存導入 | `ASSUME_YES=1 INSTALL_TAILSCALE=0 bash bootstrap_home.sh`。`SKIP_APT=1` でスキップ |
| 2 | `plasma-bench` を隣に clone | 既存なら `git pull --ff-only`（失敗しても警告のみで続行） |
| 3 | `install.sh` → `check.sh` → `source config.sh` | `PLASMA_TEST` / `NOFLUSH_PATH` の実在を確認し、無ければ中断 |
| 4 | 環境情報の採取 | 後述 |
| 5 | スモークテスト | 後述 |
| 6 | `plan add` → `plan scan` → `plan run --throttle-check` | 後述 |
| 7 | 結果を tar.gz に梱包 | `~/plasma_results_<host>_<timestamp>.tar.gz` にパスを明示して表示 |

`set -euo pipefail` を使う。作業ディレクトリは `$(dirname "${BASH_SOURCE[0]}")` から解決し、
どこから呼ばれても動くようにする。

### 再実行での再開を保証する

3日規模の実行になるため、**中断→同じコマンドで再実行で続きから再開すること**を必須要件とする。

- ビルド系（`install_openblas.sh` / `install_plasma.sh` / `install_noflush.sh`）は
  既存の SKIP 判定がそのまま効く
- 計測は `plan run` が `missing` / `partial` のみを拾い、partial は未充足 nb から再開する
- したがって `run_all.sh` 側に独自の状態管理は書かないこと

### 環境情報の採取（ステップ4）

`plasma-bench/results/env/<host>_env_<timestamp>.txt` に以下を保存する。解析時に
マシンパラメータを復元するために使う。取得に失敗した項目は握りつぶして続行すること。

- `lscpu`、`lscpu -C`（キャッシュ構成）
- `head -5 /proc/meminfo`
- `numactl -H`
- `gcc` / `gfortran` / `cmake` の `--version` 先頭行
- `${OPENBLAS_INSTALL}/include/openblas_config.h` から `OPENBLAS_VERSION` / コア名
- `/sys/devices/system/cpu/cpu0/cpufreq/scaling_governor`、
  `/sys/devices/system/cpu/intel_pstate/no_turbo`
- 両リポジトリの `git rev-parse --short HEAD`

### スモークテスト（ステップ5）

本計測の前に1点だけ計測し、失敗を数十時間後ではなく1分で検出する。

```bash
python3 -m plasma_perf bench tileqr \
    --size 1024 --nb-min 128 --nb-max 128 --ib-min 32 --ib-max 32 \
    --trials 1 --output results/smoke/smoke_tileqr.csv

python3 -m plasma_perf bench ssrfb \
    --size 2048 --n-it 5 --nb-min 128 --nb-max 128 --ib-min 32 --ib-max 32 \
    --trials 1 --output results/smoke/smoke_ssrfb.csv
```

非ゼロ終了はもちろん、**tileqr の CSV 末尾列 `GFlops` が 0 の場合も中断する**。
tileqr の欠測規約は `GFlops=0.0` なので、終了コードだけでは「起動はしたが計測できていない」
状態を検出できない。中断時は「この出力を依頼者に送ってください」と表示する。

`SMOKE_ONLY=1` でステップ5まで実行して終了するモードを用意する（依頼前の動作確認用）。

### 計測プラン（ステップ6）

`plan add` は `--step` を行ごとに変えられないため、tileqr は2回に分けて登録する。
実行順が「軽い→重い」になるよう、以下の順で登録すること
（途中で止まっても軽いほうのデータは揃っている状態にする）。

```bash
# ssrfb: MAT_SIZE 4サイズ。threads=1 固定、N_IT=50 固定
python3 -m plasma_perf plan add ssrfb \
    --sizes 1024,2048,4096,8192 --threads 1 --n-it 50 \
    --nb 32-512 --ib-min 8 --step 4 --trials 5

# tileqr: 1024/2048/4096 は step 4
python3 -m plasma_perf plan add tileqr \
    --sizes 1024,2048,4096 --threads "$(nproc)" \
    --nb 32-512 --ib-min 8 --step 4 --trials 5

# tileqr: 8192 のみ step 8
python3 -m plasma_perf plan add tileqr \
    --sizes 8192 --threads "$(nproc)" \
    --nb 32-512 --ib-min 8 --step 8 --trials 5
```

登録後に `plan scan` → `plan run --dry-run`（対象一覧の表示）→ `plan run --throttle-check`。

**`--throttle-check` は必須。** i5-9600 は 65W の非K品で、AVX2 連続負荷では
サーマルスロットリングが確実に起きる。検出記録が無いとデータの比較可能性を判断できない。
`--throttle-abort` は付けない（止まるより、記録して回し切るほうがよい）。

これらの値は冒頭で環境変数として上書き可能にしておく
（`SIZES_TILEQR` / `SIZES_TILEQR_COARSE` / `SIZES_SSRFB` / `NB_RANGE` / `STEP` /
`STEP_COARSE` / `TRIALS` / `N_IT`）。既定値は上記のとおり。

### 事前チェックと所要時間の表示

本計測の開始前に、以下を表示する。

- 所要時間の目安が**合計およそ65時間（連続2〜3日）**であること
- 計測中は PC を使わないこと（干渉が trials の中央値集計の前提を壊す）
- 中断は Ctrl-C でよく、再実行で続きから再開すること

また `/proc/meminfo` の `MemTotal` が 12GB 未満で `SIZES_TILEQR` に 8192 が含まれる場合は
警告を出す（`plasmatest` は参照行列も確保するため）。中断はしない。

---

## 変更してはいけないもの

- **`tune_ssrfb/NoFlush.cpp`** — `Gen_rand_mat` が `MAT_SIZE²` 全体を単スレッドの `rand()` で
  生成するため、MAT_SIZE=8192 では1点あたり約1秒がここに消える。非効率だが、
  **手を入れると過去に取得済みの ssrfb データとの比較可能性が失われる**。今回は触らない。
- **`plan` の `--ib-max` 未対応** — `bench` にはあるが `plan add` に無い。今回は放置する
  （`plan/cli.py` と `plan/manifest.py` の両方に手が入り、既存 `PROGRESS.md` の
  カラム構成が変わるため）。
- **CSV の命名規約と列構成** — 既存ダッシュボードとの互換のため変更しない。
- **`sync_results.sh` / `sync_plan.sh`** — 今回は Tailscale 無しで tar.gz 手渡しのため使わないが、
  他環境で使っているので削除も変更もしない。

---

## 受け入れ条件

1. `bash -n setup/run_all.sh` が通る。`shellcheck -S warning` の警告に対応済み
2. `grep -rn "plasma-perf" --include="*.md" --include="*.sh" .` が両リポジトリで0件
   （`plasma_perf` は残っていてよい）
3. 開発機（WSL2 Ubuntu）で `SKIP_APT=1 SMOKE_ONLY=1 bash setup/run_all.sh` が完走し、
   `results/smoke/smoke_tileqr.csv` の `GFlops` が0より大きい
4. 環境情報ファイルが `results/env/` に生成され、`lscpu` と両リポジトリの git rev が含まれる
5. `plan run --dry-run` の出力に、ssrfb 4行・tileqr 4行（うち8192が step 8）が
   期待どおり並ぶ
6. クリーンな環境を想定し、`LD_LIBRARY_PATH` を明示的に `unset` した状態で
   `source setup/config.sh` した後に `"${PLASMA_TEST}" dgeqrf --dim=512x512 --nb=128 --ib=32`
   が起動すること（タスク1の回帰テスト）

## コミット方針

タスクごとに分けてコミットする。タスク4は他の3つに依存するので最後。

```
fix(setup): config.sh で LD_LIBRARY_PATH を export する
docs: リポジトリ名を plasma-perf から plasma-bench に統一
chore(setup): bootstrap_home.sh の依存に tmux を追加
feat(setup): 計測協力マシン向け一括実行スクリプト run_all.sh を追加
```
