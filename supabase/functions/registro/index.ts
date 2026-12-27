// Alta de usuarios: crea la cuenta en Supabase Auth ya confirmada (no hay mail) y su perfil.
// Es pública a propósito (verify_jwt = false): quien se registra todavía no tiene sesión.
import { createClient } from "npm:@supabase/supabase-js@2.119.2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const out = (x: unknown) => new Response(JSON.stringify(x), { headers: { ...cors, "Content-Type": "application/json" } });
const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false, autoRefreshToken: false } });

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  try {
    const { usuario: nombre, clave } = await req.json();
    if (typeof nombre !== "string" || !/^[A-Za-z0-9_]{3,14}$/.test(nombre)) return out({ error: "usuario" });
    if (typeof clave !== "string" || clave.length < 6 || clave.length > 72) return out({ error: "corta" });
    const usuario = nombre.toLowerCase();
    const { data: estado, error: e1 } = await db.rpc("registro_abierto", { usuario });
    if (e1) throw e1;
    if (estado !== "ok") return out({ error: estado });
    const { data, error } = await db.auth.admin.createUser({ email: `${usuario}@fichero.invalid`, password: clave, email_confirm: true });
    if (error) {
      if (error.code === "email_exists") return out({ error: "existe" });
      if (error.code === "weak_password") return out({ error: "debil" });
      throw error;
    }
    const { data: p, error: e2 } = await db.rpc("perfil_nuevo", { id: data.user.id, usuario, nombre });
    if (e2 || p?.error) {
      await db.auth.admin.deleteUser(data.user.id);
      if (e2) throw e2;
      return out(p);
    }
    return out({ ok: true });
  } catch (e) {
    console.error(e);
    return out({ error: "falla" });
  }
});
