import { createClient } from "npm:@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Cache-Control": "no-store",
};
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });

function adminClient() {
  const url = Deno.env.get("SUPABASE_URL");
  let key = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? Deno.env.get("SERVICE_ROLE_KEY");
  const secretKeys = Deno.env.get("SUPABASE_SECRET_KEYS");
  if (!key && secretKeys) {
    try { key = JSON.parse(secretKeys).default; } catch { /* handled below */ }
  }
  if (!url || !key) throw new Error("BACKEND_CONFIG");
  return createClient(url, key, { auth: { persistSession: false, autoRefreshToken: false } });
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "POST_REQUIRED" }, 405);

  const openAiKey = Deno.env.get("OPENAI_API_KEY");
  if (!openAiKey) return json({ error: "AI_PROVIDER_NOT_CONFIGURED" }, 503);

  const authorization = req.headers.get("Authorization") ?? "";
  const jwt = authorization.replace(/^Bearer\s+/i, "");
  if (!jwt || jwt === authorization) return json({ error: "AUTH_REQUIRED" }, 401);

  let body: Record<string, unknown>;
  try { body = await req.json(); } catch { return json({ error: "INVALID_JSON" }, 400); }

  const projectId = String(body.projectId ?? "");
  const language = String(body.language ?? "en");
  const community = String(body.community ?? "Other");
  const bride = String(body.bride ?? "").trim().slice(0, 100);
  const groom = String(body.groom ?? "").trim().slice(0, 100);
  const functionName = String(body.functionName ?? "").trim().slice(0, 100);
  const dateTime = String(body.dateTime ?? "").trim().slice(0, 120);
  const venue = String(body.venue ?? "").trim().slice(0, 160);
  const familyHosts = String(body.familyHosts ?? "").trim().slice(0, 180);
  const customMessage = String(body.customMessage ?? "").trim().slice(0, 300);

  if (!/^[0-9a-f-]{36}$/i.test(projectId)) return json({ error: "INVALID_PROJECT" }, 400);
  if (!["gu", "hi", "ur", "en"].includes(language)) return json({ error: "UNSUPPORTED_LANGUAGE" }, 400);
  if (!bride || !groom || !functionName || !dateTime || !venue) {
    return json({ error: "ADD_COUPLE_FUNCTION_DATE_AND_VENUE_FIRST" }, 400);
  }

  let admin;
  try { admin = adminClient(); } catch { return json({ error: "BACKEND_CONFIG" }, 503); }
  const { data: userData, error: authError } = await admin.auth.getUser(jwt);
  const user = userData?.user;
  if (authError || !user) return json({ error: "INVALID_SESSION" }, 401);

  const { data: project, error: projectError } = await admin
    .from("wedding_projects")
    .select("id, owner_customer_id")
    .eq("id", projectId)
    .maybeSingle();
  if (projectError || !project) return json({ error: "PROJECT_NOT_FOUND" }, 404);
  if (project.owner_customer_id !== user.id) return json({ error: "PROJECT_ACCESS_DENIED" }, 403);

  const languageName = ({ gu: "Gujarati", hi: "Hindi", ur: "Urdu", en: "English" } as Record<string, string>)[language];
  const prompt = [
    "Write polished, warm, culturally respectful wedding invitation copy.",
    "Return ONLY a JSON object with exactly these string fields: headline, invitation_message, blessing_line, closing_line.",
    "Write all four values in " + languageName + " script. Urdu must be Urdu script and suitable for right-to-left reading.",
    "Use the supplied names and event details exactly. Do not invent dates, times, addresses, religious rituals, relationships, or promises.",
    "Do not add religious wording unless the community or supplied custom message explicitly asks for it.",
    "Keep invitation_message to 2 or 3 short sentences suitable for a mobile invitation video.",
    "Community/tradition: " + community,
    "Bride: " + bride,
    "Groom: " + groom,
    "Function: " + functionName,
    "Date and time: " + dateTime,
    "Venue: " + venue,
    "Family/hosts: " + familyHosts,
    "Customer's own message: " + customMessage,
  ].join("\n");

  try {
    const response = await fetch("https://api.openai.com/v1/responses", {
      method: "POST",
      headers: { Authorization: "Bearer " + openAiKey, "Content-Type": "application/json" },
      body: JSON.stringify({
        model: "gpt-4.1-mini",
        input: [{ role: "user", content: [{ type: "input_text", text: prompt }] }],
        max_output_tokens: 650,
      }),
    });
    const result = await response.json();
    if (!response.ok) return json({ error: "AI_PROVIDER_REQUEST_FAILED" }, 502);
    const outputText = result.output?.flatMap((item: any) => item.content ?? [])
      .find((item: any) => item.type === "output_text")?.text ?? result.output_text;
    if (typeof outputText !== "string") return json({ error: "AI_EMPTY_RESPONSE" }, 502);
    const cleanedText = outputText.trim().replaceAll("\x60\x60\x60json", "").replaceAll("\x60\x60\x60", "").trim();
    const parsed = JSON.parse(cleanedText);
    const copy = {
      headline: String(parsed.headline ?? "").trim().slice(0, 100),
      invitation_message: String(parsed.invitation_message ?? "").trim().slice(0, 500),
      blessing_line: String(parsed.blessing_line ?? "").trim().slice(0, 240),
      closing_line: String(parsed.closing_line ?? "").trim().slice(0, 180),
    };
    if (!copy.headline || !copy.invitation_message || !copy.closing_line) {
      return json({ error: "AI_RESPONSE_INVALID" }, 502);
    }
    return json({ ok: true, copy, language, provider: "OpenAI Responses API" });
  } catch {
    return json({ error: "AI_INVITATION_GENERATION_FAILED" }, 502);
  }
});
