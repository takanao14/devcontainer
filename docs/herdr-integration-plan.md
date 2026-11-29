# Herdr 連携計画

## 方針

Herdr はホストで動作する任意の端末管理ツールとし、tmux と同じく前面実行する CLI を
維持する手段の一つとする。共通環境の成立条件には含めず、イメージに Herdr を含めない。
各ペインでは既存の Make 操作とランチャーを使用し、マウント、ネットワーク、
状態ボリューム、承認設定は通常の起動と同一とする。
toolbox1 では Herdr をエージェント専用アカウントで動作させる
（[toolbox1 運用計画](toolbox1-operation-plan.md)）。

以下の前提は herdr 0.9.5 と同版の公式資料に基づく。
[エージェントの状態検出](https://raw.githubusercontent.com/herdrdev/herdr/v0.9.5/docs/next/website/src/content/docs/agents.mdx)、
[セッションの復元](https://raw.githubusercontent.com/herdrdev/herdr/v0.9.5/docs/next/website/src/content/docs/session-state.mdx)

## エージェントの識別と状態

- Herdr はペインの前面プロセスからエージェントを識別し、画面下部の表示から
  `idle`・`working`・`blocked` を判定する。ランチャーは `docker` を前面で実行するため、
  識別にはホスト側プロセスへの `HERDR_AGENT` の指定を必要とする。
  コンテナ内での指定は識別に使用されない。
- ランチャーは `HERDR_ENV=1` の場合に限り、`claude`・`codex`・`agy` 操作では
  操作名と同じ値の `HERDR_AGENT` を `docker` の実行環境に設定する。
  値は Herdr の検出マニフェスト名と一致する。
  `shell` 操作と Herdr 外での起動には設定しない。
- `blocked` の判定は画面表示に基づく推定であり、承認の判断材料としない。
  承認は従来どおり CLI の承認チェックが担う。

## 分離境界

- Herdr の API ソケット、`HERDR_*` 環境変数、ホストの Herdr 設定をコンテナに渡さない。
  ソケットはホストの全ペインの操作とコマンド実行を可能にするため、
  コンテナ内のエージェントに与えると分離境界を迂回できる。
- ホストからコンテナ内エージェントへの `herdr agent prompt`・`wait`・`read` は、
  ホストの端末操作として扱う。コンテナ内からホストの Herdr は操作できない。
- ホストにインストールした Herdr のエージェント連携フックは、コンテナ内の CLI に
  適用されない。コンテナの状態ボリュームへの連携フックの導入は行わない。

## セッションの保持と復元

- Herdr クライアントの切り離しでは、ペイン内のランチャーとコンテナは継続する。
- Herdr サーバーの再起動ではペインのプロセスが終了し、対応するコンテナも終了する。
  連携フックがセッション識別子を報告しないため、Herdr によるネイティブな会話の再開は
  行われない。ホストの CLI で `--resume` を実行させる経路を作らない。
- 会話の再開は、コンテナの状態ボリュームを使用した CLI の操作として行う。
- Herdr のペイン内で tmux を使用しない。tmux が前面プロセスになり、エージェントを識別できない。
- Codex のリモート用環境は端末から独立しており、Herdr のペインからは
  `codex-remote-*` 操作の入口としてのみ使用する。

## 制約

- `herdr worktree` が作成する worktree は別の絶対パスとなり、別の `PROJECT` として
  扱われる。状態ボリュームも独立し、初回サインインを必要とする。
- `docker run -t` の既定の `TERM` は `xterm`。色表示の差異は `TERM`・`COLORTERM` の
  受け渡しで扱い、Herdr 固有の変数は受け渡しの対象に含めない。

## 検証

- Herdr のペインで `make claude`・`make codex`・`make agy` を起動し、`herdr agent list` で
  エージェントとして識別されることを確認する。
- 承認待ちが `blocked` と判定されることを `herdr agent explain` で確認する。
- コンテナ内で `HERDR_*` 環境変数と Herdr ソケットが存在しないことを確認する。
- クライアントの切り離し・再接続後にペインとコンテナが継続することを確認する。
- ペインを閉じた場合と Herdr サーバーを再起動した場合に、`--rm` のコンテナが
  終了・削除され、残存しないことを確認する。
- Herdr サーバーの再起動後に、ホストの CLI による再開が実行されないことを確認する。
- ランチャーの変更は `make -n` と `make test` で確認し、Herdr 外での起動に
  `HERDR_AGENT` が設定されないことを確認する。
