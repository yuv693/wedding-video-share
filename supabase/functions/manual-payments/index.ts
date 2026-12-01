import "jsr:@supabase/functions-js/edge-runtime.d.ts";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Cache-Control": "no-store",
};

Deno.serve((req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  return new Response(JSON.stringify({
    error: "MANUAL_PAYMENT_DISABLED",
    note: "Manual UPI/QR payment submission is disabled. Use the ₹290 Razorpay checkout in Wedding Video Share."
  }), {
    status: 410,
    headers: { ...cors, "Content-Type": "application/json" },
  });
});
