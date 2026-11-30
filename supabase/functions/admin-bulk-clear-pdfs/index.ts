import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2";

const BUCKET = "field-pdfs";
const PAGE_SIZE = 1000;
const MAX_OBJECTS = 200_000;

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function jsonResponse(body: Record<string, unknown>, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

function parseKeySet(raw: string | undefined): Record<string, string> {
  if (!raw) return {};
  try {
    const parsed = JSON.parse(raw);
    return parsed && typeof parsed === "object" ? parsed : {};
  } catch {
    return {};
  }
}

async function listAllObjects(storage: any): Promise<{ paths: string[]; bytesTotal: number }> {
  const paths: string[] = [];
  let bytesTotal = 0;
  const visited = new Set<string>();

  async function walk(prefix: string): Promise<void> {
    if (visited.has(prefix)) return;
    visited.add(prefix);
    let offset = 0;

    while (true) {
      const { data, error } = await storage.from(BUCKET).list(prefix, {
        limit: PAGE_SIZE,
        offset,
        sortBy: { column: "name", order: "asc" },
      });
      if (error) {
        throw new Error("Storageの写真PDF一覧を取得できません: " + error.message);
      }

      const entries = Array.isArray(data) ? data : [];
      for (const entry of entries) {
        const path = prefix ? prefix + "/" + entry.name : entry.name;
        if (entry.id === null) {
          await walk(path);
        } else {
          paths.push(path);
          const size = Number(entry.metadata?.size ?? entry.metadata?.contentLength ?? 0);
          if (Number.isFinite(size) && size > 0) bytesTotal += size;
          if (paths.length > MAX_OBJECTS) {
            throw new Error("写真PDFが20万件を超えているため、この一括削除では処理できません。登録データはまだ削除していません。");
          }
        }
      }
      if (entries.length < PAGE_SIZE) break;
      offset += entries.length;
    }
  }

  await walk("");
  return { paths, bytesTotal };
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  if (req.method !== "POST") {
    return jsonResponse({ ok: false, message: "POST only" }, 405);
  }

  const authorization = req.headers.get("Authorization") || "";
  const jwt = authorization.replace(/^Bearer\s+/i, "");
  if (!jwt) {
    return jsonResponse({ ok: false, message: "ログインが必要です。" }, 401);
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL") || "";
  const publishableKeys = parseKeySet(Deno.env.get("SUPABASE_PUBLISHABLE_KEYS"));
  const secretKeys = parseKeySet(Deno.env.get("SUPABASE_SECRET_KEYS"));
  const anonKey = publishableKeys.default ||
    Deno.env.get("SUPABASE_ANON_KEY") ||
    Deno.env.get("SUPABASE_PUBLISHABLE_KEY") || "";
  const serviceRoleKey = secretKeys.default ||
    Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ||
    Deno.env.get("SUPABASE_SECRET_KEY") || "";

  if (!supabaseUrl || !anonKey || !serviceRoleKey) {
    return jsonResponse({
      ok: false,
      message: "Edge Functionのサーバー環境設定が不足しています。データは変更していません。",
    }, 500);
  }

  // User-scoped client carries the caller's JWT for team-role checks and the reset RPC.
  const userClient = createClient(supabaseUrl, anonKey, {
    auth: { persistSession: false, autoRefreshToken: false },
    global: { headers: { Authorization: authorization } },
  });

  // Secret key remains server-side and is used only for cross-member Storage inventory/deletion.
  const adminClient = createClient(supabaseUrl, serviceRoleKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  let resetDone = false;
  try {
    const { data: userData, error: userError } = await userClient.auth.getUser(jwt);
    if (userError || !userData.user) {
      return jsonResponse({
        ok: false,
        message: "ログイン状態を確認できません。再ログインしてください。",
      }, 401);
    }

    const { data: member, error: memberError } = await userClient
      .from("team_members")
      .select("role")
      .eq("user_id", userData.user.id)
      .maybeSingle();

    if (memberError) {
      throw new Error("チーム権限を確認できません: " + memberError.message);
    }
    if (member?.role !== "admin") {
      return jsonResponse({
        ok: false,
        message: "この操作は管理者アカウントのみ実行できます。",
      }, 403);
    }

    let body: Record<string, unknown> = {};
    try {
      const parsed = await req.json();
      if (parsed && typeof parsed === "object") body = parsed as Record<string, unknown>;
    } catch {
      // Invalid or empty body is rejected by the mode check below.
    }

    const mode = body.mode;
    if (mode !== "preview" && mode !== "delete") {
      return jsonResponse({
        ok: false,
        message: "mode は preview または delete を指定してください。",
      }, 400);
    }

    // The service-role client sees all members' files regardless of per-user Storage RLS.
    // The complete listing is validated before any database reset is performed.
    const inventory = await listAllObjects(adminClient.storage);

    if (mode === "preview") {
      return jsonResponse({
        ok: true,
        preview: true,
        files_total: inventory.paths.length,
        files_bytes: inventory.bytesTotal,
      });
    }

    // This RPC independently checks auth.uid() and the admin role, then increments revisions
    // and sets a reset epoch so stale/offline devices cannot restore pre-reset records.
    const { data: reset, error: resetError } = await userClient.rpc("admin_clear_registered_data");
    if (resetError) {
      return jsonResponse({
        ok: false,
        reset: false,
        message: "登録データを初期化できません: " + resetError.message,
      }, 400);
    }
    if (!reset?.reset_epoch) {
      return jsonResponse({
        ok: false,
        reset: false,
        message: "初期化結果を確認できませんでした。データは変更していません。",
      }, 500);
    }
    resetDone = true;

    let deleted = 0;
    for (let i = 0; i < inventory.paths.length; i += PAGE_SIZE) {
      const batch = inventory.paths.slice(i, i + PAGE_SIZE);
      const { error } = await adminClient.storage.from(BUCKET).remove(batch);
      if (error) {
        return jsonResponse({
          ok: false,
          reset: true,
          files_total: inventory.paths.length,
          files_deleted: deleted,
          message: "登録データの初期化は完了しましたが、写真PDFの削除が途中で止まりました: " + error.message,
        });
      }
      deleted += batch.length;
    }

    return jsonResponse({
      ok: true,
      reset: true,
      files_total: inventory.paths.length,
      files_deleted: deleted,
      files_bytes: inventory.bytesTotal,
      field_counts: reset.field,
      invoice_counts: reset.invoice,
      preserved_builtin_items: reset.preserved_builtin_items,
    });
  } catch (error) {
    return jsonResponse({
      ok: false,
      reset: resetDone,
      message: error instanceof Error ? error.message : "一括削除処理でエラーが発生しました。",
    }, resetDone ? 200 : 500);
  }
});
