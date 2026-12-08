// Kalendář holiče k odběru (Google kalendář a jiné): GET /functions/v1/kalendar?t=<tajný odkaz> vrátí text/calendar.
// Bez přihlášení – přístup dává jen tajný odkaz (public.kalendar_ics). Funkce nemá vyšší práva než nepřihlášený návštěvník.
Deno.serve(async (req: Request) => {
  const t = new URL(req.url).searchParams.get("t") || "";
  if (req.method !== "GET" && req.method !== "HEAD") return new Response("Method not allowed", { status: 405 });
  if (!/^[0-9a-f]{32,128}$/.test(t)) return new Response("Not found", { status: 404 });
  const klic = Deno.env.get("SUPABASE_ANON_KEY") || "";
  const r = await fetch(Deno.env.get("SUPABASE_URL") + "/rest/v1/rpc/kalendar_ics", {
    method: "POST",
    headers: { "Content-Type": "application/json", apikey: klic, Authorization: "Bearer " + klic },
    body: JSON.stringify({ p_token: t }),
  });
  if (!r.ok) return new Response("Error", { status: 502 });
  const ics = await r.json();
  if (typeof ics !== "string" || !ics) return new Response("Not found", { status: 404 });
  return new Response(req.method === "HEAD" ? null : ics, {
    headers: { "Content-Type": "text/calendar; charset=utf-8", "Cache-Control": "no-store", "Access-Control-Allow-Origin": "*", "Content-Disposition": 'inline; filename="kabinet-holicu.ics"' },
  });
});
