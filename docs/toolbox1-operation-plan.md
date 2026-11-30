# toolbox1 運用計画

## 目的

homelab の常時稼働 VM `toolbox1` 上のプロジェクト別コンテナで Claude Code と Codex を実行し、
iPhone から指示・承認・結果確認を行う。エージェントはコンテナ内だけで実行し、
toolbox1 のログインアカウントが持つ秘密情報と sudo 権限から分離する。
コンテナの構成、マウント、承認設定、状態ボリュームは
[実装計画](devcontainer-implementation-plan.md)に従う。

toolbox1 の VM 構成と code-server の既存方針は homelab の ADR-0031 に記載されている。
本計画のうち homelab の構成変更に属する要件は、homelab 側で ADR として扱う。

## macOS 環境との差異

イメージ、Make 操作、`PROJECT`・`MOUNTS`・`NETWORK` の指定、承認設定、
プロジェクト別・CLI 別の状態ボリューム、CLI の更新方針は両環境で共通とする。

| 項目 | macOS | toolbox1 |
| --- | --- | --- |
| ホスト | Mac（ARM64）、OrbStack の Docker | pve 上の Ubuntu 26.04 VM（x86_64） |
| 稼働 | ホストのスリープ中は停止 | 常時稼働。VM 再起動後は明示的に起動 |
| 実行ユーザー | Mac のログインユーザー | 専用アカウント `agent` |
| ランタイム | Docker | rootless Podman と keep-id |
| ソースの所有者 | OrbStack が Mac のユーザーに対応付ける | keep-id で `agent` に対応付ける |
| LAN への通信 | `bridge` で到達可能 | ホストの nftables でプライベートアドレス宛てを拒否 |
| 端末の保持 | ホストの tmux または Herdr | `agent` の Herdr |
| iPhone からの経路 | Remote Control・Codex remote-control | 同左と、vpngw 経由の SSH・Herdr |
| 編集 | ホストの IDE | `agent` 用の code-server |
| push | ホストのユーザーの認証 | `agent` のホスト側のリポジトリ限定鍵 |
| サインイン | ホストのブラウザで完了 | 他端末のブラウザ。Codex はデバイスコード認証 |
| イメージのビルド | ARM64 のネイティブビルド | x86_64 のネイティブビルド |
| 状態ボリュームの保存先 | OrbStack の VM | `agent` の Podman ストレージ |

Remote Control のセッション名の設定と、利用上限のアカウント全体での共有は両環境に共通する。

## 実行アカウント

- エージェント専用のローカルアカウント `agent` を使用する。固定の UID/GID、
  他のアカウントと重ならない subuid/subgid、lingering を持つ。
- `agent` は sudo を持たない。ホームに AGE 鍵、kubeconfig、クラウド・Proxmox の
  トークンなどのインフラ用の秘密情報を置かない。
- ログインアカウントでは claude / codex を実行しない。`agent` のホストにも両 CLI を導入しない。
- iPhone の SSH 公開鍵は `agent` だけに登録し、ログインアカウントには登録しない。
  リモートからの到達経路は vpngw に限定する。

## agent の操作環境

- `agent` のホスト環境は、コンテナの起動・管理と push のための最小限の運用環境とする。
  作業用のツールチェーンと CLI はコンテナに置く。
- 内容は homelab の構成管理で宣言する。対象は Podman、Herdr とその設定、
  最小限のシェル設定、push 用の Git 設定と限定鍵の配置、`agent` 用の code-server とする。
- dotfiles と個人設定は `agent` に展開しない。`agent` のホームはコンテナから抜け出した
  プロセスが読み書きできる範囲であり、利用者の範囲とは区別する。
- 本リポジトリは `agent` のホームに手作業で clone・更新する。イメージの切り替えは
  既存の方針どおり、ビルド・検証後の明示的な操作とする。
- ログインアカウントの環境は利用者の範囲であり、本計画の対象としない。

## コンテナランタイム

- rootless Podman を使用する。Docker と docker グループは使用しない。
- ランチャーは `DOCKER=podman` で Podman を使用し、Podman の場合は
  `--userns=keep-id:uid=1000,gid=1000` を付与する。コンテナの `developer` は
  `agent` の UID に対応し、バインドマウントで作成されるファイルの所有者は `agent` となる。
- Docker を使用する環境（macOS の OrbStack など）の起動内容は変更しない。
- イメージは toolbox1 上で `agent` が x86_64 のネイティブビルドとして作成・検証する。
  ロック、48時間の待機、候補イメージの扱いは既存の方針に従う。
- コンテナから Podman・Herdr の API ソケット、SSH エージェント、ホストのホームを利用できない。

## ネットワーク

- 外向き通信は、root が管理するホストの nftables で `agent` の UID 単位に制御する。
  `agent` とコンテナ内のプロセスから規則を変更できない。
- プライベートアドレス宛ての通信は拒否する。例外は内部 DNS（resolver1/2）の 53 番と、
  個別に承認した内部サービスに限る。インターネット宛ての通信は許可する。
- コンテナからホストのループバック上のサービス（code-server など）に到達できない。
- `NETWORK=none` を既定とし、認証・推論・リモート接続では `NETWORK=bridge` を明示する。
  ホストの通信制御は `NETWORK` の指定に関わらず適用される。

## iPhone からの利用

- 指示・承認・結果確認の主経路は Claude Remote Control と Codex remote-control とする。
  コンテナからの外向き HTTPS で接続し、待ち受けポートを公開しない。
- 起動・停止・状態確認・サインインは、iPhone の SSH クライアントから `agent@toolbox1` に
  接続した Herdr で行う。Herdr の連携方針は[Herdr 連携計画](herdr-integration-plan.md)に従う。
- Herdr は `agent` のホストで動作する。homelab の構成管理で、リリースタグと sha256 を
  固定した Linux x86_64 バイナリーを root 所有の `/usr/local/bin/herdr` に導入する。
  版の更新は公開後2日の待機を経た Renovate の PR とし、レビュー時に GitHub の
  attestation で発行元を確認する。
- `agent` の Herdr 設定は `[update] version_check = false` とする。`herdr update`、
  `herdr --remote` による自動導入、Herdr のエージェント連携の導入は使用しない。
- 検出マニフェストの更新確認（`manifest_check`）は有効とする。マニフェストは実行コードではなく
  画面判定のデータであり、CLI の画面変更への追従を優先する。
- Claude の前面実行は Herdr のペインで維持する。Codex は `codex-remote-*` 操作による
  端末から独立した環境を使用する。
- Remote Control のセッション名はプロジェクトを識別できる値とし、ランチャーが
  `CLAUDE_REMOTE_CONTROL_SESSION_NAME_PREFIX` を設定する。
  既定のコンテナのホスト名には依存しない。

## サブスクリプション認証

- 認証はプロジェクト別・CLI 別の状態ボリュームごとに、コンテナ内でのサインインで行う。
  ホストや他の環境の認証情報はコピーしない。
- Claude は `claude auth login` による claude.ai のログインを使用する。
  Remote Control が対応しない `claude setup-token`、`CLAUDE_CODE_OAUTH_TOKEN`、API キーは使用しない。
- Codex は `codex login --device-auth` による ChatGPT のログインを使用する。
  localhost コールバックのためのポート公開は行わない。
- Claude のログインには利用で延長されない期限がある。状態確認の操作は、
  各状態ボリュームのログイン期限（`claude auth status --text` の `Sign-in ends`）を表示する。
  再ログインは SSH 経由で手動で行う。
- 利用上限はアカウント全体で共有される。同時に稼働させるプロジェクトは1〜2とする。
- 使用を終えた状態ボリュームは、削除前にログアウトして認証情報を失効させる。

## ソースと Git

- プロジェクトは `agent` のホーム配下に clone し、`PROJECT` で指定する。
- コンテナには Git の書き込み用の認証を置かない。エージェントの作業はコミットまでとする。
- push は `agent` のホスト側のシェルで行う。認証にはリポジトリ単位に書き込みを限定した
  鍵を使用し、コンテナにマウントしない。
- iPad からの編集には、`agent` として起動する専用の code-server を使用する。
  ログインアカウントの既存 code-server とはポート・パスワード・公開名を分ける。
  統合ターミナルは `agent` の権限で動作する。

## 資源とライフサイクル

- toolbox1 の 16 GiB を code-server と共有し、同時稼働は1〜2プロジェクトとする。
  コンテナごとのメモリ上限を設定する。
- VM の再起動後、Herdr、コンテナ、CLI は自動起動しない。SSH 経由での明示的な起動とする。
- 状態ボリュームは `agent` の Podman ストレージに保存され、既存のバックアップ・復元手順の対象とする。

## 分離上の制約

- コンテナから抜け出したプロセスは `agent` の権限を持ち、`agent` のホームにある
  push 用の鍵と、全プロジェクトのソース・状態ボリュームにアクセスできる。
  鍵の書き込み範囲をリポジトリ単位に限定することで影響を抑える。
- `agent` の SSH 鍵や code-server のパスワードを持つ者は、`agent` の権限で
  全プロジェクトを操作できる。
- Remote Control の接続中、会話は Anthropic のサーバーに保存される。

## 責務の分担

| 対象 | 責務 |
| --- | --- |
| 本リポジトリ | Podman 対応（`DOCKER=podman`、keep-id、イメージ名の `localhost/` 接頭辞、`--format` の差異、`--init`）、セッション名、ログイン期限の表示、コンテナのメモリ上限、本計画と README |
| homelab | `agent` アカウント（podman ロールの rootless 準備を使用）、nftables、SSH 鍵の配置、Herdr の固定導入と `agent` 用設定、`agent` の最小限のシェル・Git 設定、`agent` 用 code-server と Caddy の経路、ADR |

## 検証

- toolbox1 上の `agent` が Podman で `make build` とスモークテストを完了し、
  両 CLI が `developer` として起動することを確認する。
- バインドマウントで作成されたファイルの所有者が `agent` であり、`agent` の code-server から
  編集できることを確認する。
- コンテナから Podman・Herdr のソケット、SSH エージェント、ホストのホーム、
  ホストのループバック上のサービスにアクセスできないことを確認する。
- コンテナからプライベートアドレスへの通信が拒否され、内部 DNS と
  インターネットへの通信が成功することを確認する。`agent` から nftables を変更できないことを確認する。
- 状態ボリュームごとのサインイン、ログイン期限の表示、再ログインを確認する。
- iPhone から Remote Control と Codex の接続・承認・拒否を確認し、
  セッション名でプロジェクトを識別できることを確認する。
- `agent` に dotfiles 由来の設定がないことと、対話・非対話の SSH の両方で `herdr` が
  `/usr/local/bin/herdr` を指し、`agent` から書き換え・`herdr update` ができないことを確認する。
- iPhone の SSH クライアントから Herdr に接続し、起動・停止・状態確認ができることを確認する。
- 2プロジェクトの同時稼働で、メモリ上限と状態の分離を確認する。
- VM 再起動後に自動起動しないことと、明示的な起動で接続登録が再利用されることを確認する。
- `agent` のホスト側から限定鍵で push でき、他のリポジトリには書き込めないことを確認する。
- 検証のためだけにインフラをデプロイしない。homelab の変更は homelab 側の手順で適用する。
