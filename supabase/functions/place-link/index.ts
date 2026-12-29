// Supabase Edge Function — link share tempat versi lama -> redirect ke
// halaman redirect di GitHub Pages.
//
// Kenapa tidak HTML langsung: gateway Supabase menulis ulang respons GET
// `text/html` dari Edge Function jadi `text/plain` (+ CSP sandbox), jadi
// browser cuma menampilkan kode HTML mentah. Halaman redirect-nya sekarang
// ada di https://ibnuakill.github.io/tenmu_lp/place/?id=<id>.
//
// URL publik: https://<project>.supabase.co/functions/v1/place-link?id=<place_id>
// Publik (--no-verify-jwt): penerima link belum login.
import { serve } from "https://deno.land/std@0.177.0/http/server.ts";

const REDIRECT_BASE = "https://ibnuakill.github.io/tenmu_lp/place/";

serve((req) => {
  if (req.method === "OPTIONS") {
    return new Response(null, { status: 204 });
  }
  if (req.method !== "GET" && req.method !== "HEAD") {
    return new Response("Method not allowed", { status: 405 });
  }

  const url = new URL(req.url);
  const pathId = url.pathname.split("/").filter((s) => s.length > 0).pop() ?? "";
  const rawId = url.searchParams.get("id") ?? pathId;
  const id = rawId.replace(/[^0-9A-Za-z_-]/g, "");

  const target = id ? `${REDIRECT_BASE}?id=${id}` : REDIRECT_BASE;
  return new Response(null, {
    status: 302,
    headers: { Location: target, "Cache-Control": "no-store" },
  });
});
