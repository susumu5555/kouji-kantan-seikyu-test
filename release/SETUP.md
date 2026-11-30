# 工事かんたん請求 完成版 v274 — 初回セットアップ

## 重要
- このフォルダーは配布用の独立版です。既存のルート版・既存Supabaseには変更を加えません。
- この版はブラウザ保存領域を `koujiReleaseV274:` で分離します。旧アプリの現場・見積データを読み込みません。
- 公開用のSupabase Publishable Keyだけをブラウザに設定します。Secret Key / service_role key / Database PasswordはHTMLやGitHubへ絶対に保存しません。
- SQLは必ず新規プロジェクト `kouji-kantan-release` のSQL Editorで実行してください。

## 1. データベース構築
1. Supabase Dashboardで `kouji-kantan-release` を開く。
2. 左メニューの SQL Editor → New query。
3. `supabase/migrations/202611300001_initial.sql` の全文を貼り付けてRun。
4. エラーが出た場合は、エラー全文を確認するまでユーザー登録や配布を進めない。

## 2. 5人のアカウント作成
1. Authentication → Users → Add userで5人分のアカウントを作成する。
2. 各ユーザーのUUIDを控える。メールアドレスと初期パスワードは本人に安全な方法で伝える。
3. SQL Editorで以下の例を実際のUUID・表示名に置き換えて実行する。

```sql
insert into public.team_members (user_id, display_name, role)
values
  ('UUID-1', '管理者', 'admin'),
  ('UUID-2', 'メンバー2', 'member'),
  ('UUID-3', 'メンバー3', 'member'),
  ('UUID-4', 'メンバー4', 'member'),
  ('UUID-5', 'メンバー5', 'member');
```

UUIDはAuthentication → Usersに表示されるIDを使用する。仮の値のまま実行しない。

## 3. Auth設定
- Authentication → URL ConfigurationでSite URLを配布用URLに設定する。
- Redirect URLsに `https://susumu5555.github.io/kouji-kantan-seikyu-test/release/**` を追加する。
- メール確認を有効にする場合は、各ユーザーが確認メールを完了してからログインする。

## 4. RLSテスト
Supabase CLI環境で `supabase/tests/rls_smoke.test.sql` を実行する。pgTAPが利用できる環境でテスト結果10件がすべて成功することを確認する。
また、実アカウント5名でログインし、未登録アカウントが拒否されること、チーム内で現場・見積・PDFを共有できることを別途確認する。

## 5. 配布URL
GitHub Pagesがmainブランチのルートを公開している場合：
`https://susumu5555.github.io/kouji-kantan-seikyu-test/release/`

## 6. 完了判定
このSQLファイルの配置だけではSupabaseへの適用は完了しない。SQL実行、5人のメンバー登録、Auth URL設定、RLSテスト、端末間同期テストのすべてが確認できるまで「完成・公開済み」と扱わない。
