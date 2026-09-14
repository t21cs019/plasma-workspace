# plasma-workspace

PLASMA 計測・チューニングの **ネイティブ環境ビルド専用**リポジトリ。
OpenBLAS / PLASMA / NoFlush（Tune_SSRFB）をすべて `~/Library` 配下にソースから
ビルドする（**sudo 不要**）。マシンごとに1回だけ実行する。

Python の計測・チューニングコードは別リポジトリ
[`plasma-bench`](https://github.com/t21cs019/plasma-bench) が持つ。両者は
**submodule ではなく、隣り合わせに clone** して使う（`plasma-bench` の
`run_campaign.sh` が `../plasma-workspace/setup/config.sh` を自動で読み込む）。

```
~/Workspace/
├── plasma-workspace/   ← このリポジトリ（ネイティブライブラリのビルド）
└── plasma-bench/        ← 計測・チューニング・可視化（Python）
```

## セットアップ（マシンごとに1回）

```bash
# 1. このリポジトリを clone
git clone https://github.com/t21cs019/plasma-workspace.git
cd plasma-workspace

# 2.（家庭マシンのみ）ビルド依存を一括導入 + Tailscale。sudo を使う
#    ※ 研究室・共有サーバでは実行しないこと
bash setup/bootstrap_home.sh

# 3. 必要ならパス・バージョンを編集（既定は ~/Library, OpenBLAS 0.3.28）
vi setup/config.sh

# 4. ネイティブ環境を一括ビルド（OpenBLAS → PLASMA → NoFlush）
bash setup/install.sh

# 5. 確認
bash setup/check.sh
```

ビルド後、`plasmatest`（tileqr 用）と `NoFlush`（ssrfb 用）が `~/Library` 配下に
入り、`setup/config.sh` が `PLASMA_TEST` / `NOFLUSH_PATH` として export する。

> **家庭マシン（自分専用）** は手順2の `bootstrap_home.sh` で `build-essential` /
> `gfortran` / `cmake` / `git` / `wget` / `curl` / `python3` 等と Tailscale を
> sudo で一括導入できる。
>
> **研究室・共有サーバ**では `bootstrap_home.sh` を使わないこと（sudo 前提）。
> すべて `~/Library` 配下にビルドするので追加権限は不要だが、ビルドツール
> （gcc/gfortran/make/cmake/git/wget/python3）は各自 `module load` 等で用意する。
> `python3` は PLASMA のビルドに必要。

## 計測・チューニング（plasma-bench を隣に clone）

```bash
cd ..
git clone https://github.com/t21cs019/plasma-bench.git
cd plasma-bench

# 計測だけなら追加インストール不要（標準ライブラリで動く）
# チューニング/可視化を使う場合のみ（uv）:
bash scripts/setup_python.sh

# 計測（tmux ラッパー経由。config.sh は自動で読まれる）
scripts/run_campaign.sh -- python -m plasma_perf bench tileqr --size 4096 --trials 5
scripts/run_campaign.sh -- python -m plasma_perf bench ssrfb --trials 5
```

詳細は plasma-bench の README を参照。

## SSRFB カーネル計測ツール（NoFlush）

`tune_ssrfb/` に NoFlush のソースを**同梱**している（外部リポジトリの clone はしない）。
`install_noflush.sh` がここからビルドする。**MAT_SIZE（行列サイズ）と N_IT（反復回数）は
実行時引数で指定できる**（`plasma-bench` の bench ラッパーからも指定可能）:

```
NoFlush [NB] [IB] [MAT_SIZE=4096] [N_IT=50]
```

BLAS バックエンドは既定 OpenBLAS（このワークスペースの PLASMA ビルドに合わせる）。
MKL 版 PLASMA を使う場合は同梱 Makefile（MKL 前提）で:

```bash
NOFLUSH_USE_MKL=1 bash setup/install_noflush.sh
```

## 含まれるもの

```
setup/
  bootstrap_home.sh      家庭マシン専用: apt 依存一括導入 + Tailscale（sudo 使用）
  config.sh              共通設定（インストール先・URL・PLASMA_TEST/NOFLUSH_PATH）
  install.sh             OpenBLAS → PLASMA → NoFlush を一括ビルド
  install_openblas.sh    OpenBLAS をソースからビルド
  install_plasma.sh      PLASMA を clone してビルド（LD_LIBRARY_PATH も ~/.bashrc に追記）
  install_noflush.sh     同梱 tune_ssrfb/ から NoFlush をビルド（OpenBLAS 既定 / MKL 切替可）
  check.sh               ビルド結果の確認
tune_ssrfb/
  NoFlush.cpp            DSSRFB/DTSMQR カーネル単体計測（MAT_SIZE/N_IT 実行時指定可）
  MultCallFlushLRU.cpp   FlushLRU 版（キャッシュフラッシュ込み。nb 内部スイープ）
  Makefile               MKL 前提のビルド定義
```
