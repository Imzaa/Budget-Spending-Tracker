// Supabase Edge Function: email-webhook
// POST /functions/v1/email-webhook
//
// Inbound email webhook for bank/FPX/e-wallet receipt emails (Phase 3
// capture channel). Configure an email provider (Resend Inbound,
// Postmark, Cloudflare Email Workers) to POST parsed emails here with
// a shared secret.
//
// Expected payload (normalized shape):
// {
//   "from": "noreply@maybank2u.com.my",
//   "subject": "Transaction Alert",
//   "text": "You have paid RM18.50 to ZUS COFFEE ... ref 12345678AB",
//   "user_email": "user@example.com"   // the forwarded-to alias that
//                                       identifies the app user
// }
//
// The function extracts (amount, merchant, reference) with regex
// rules per Malaysian bank format, matches the user by the receiving
// alias, and inserts a pending transaction via service role (RLS
// bypassed because this is a server-side trusted flow).
//
// AUTH: callers must present the EMAIL_WEBHOOK_SECRET header.

const CORS_HEADERS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type, x-webhook-secret",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const SECRET = Deno.env.get("EMAIL_WEBHOOK_SECRET") ?? "";

// Extraction rules per sender. First regex match wins.
const BANK_RULES = [
  {
    sender: /maybank/i,
    amount: /RM\s*([\d,]+(?:\.\d{2})?)/i,
    merchant: /(?:to|paid to)\s+([A-Z0-9 .&'-]{2,40})/i,
    reference: /(?:ref|reference)[\s: no.]*([A-Z0-9-]{6,30})/i,
  },
  {
    sender: /cimb/i,
    amount: /RM\s*([\d,]+(?:\.\d{2})?)/i,
    merchant: /(?:to|at)\s+([A-Z0-9 .&'-]{2,40})/i,
    reference: /(?:ref|reference)[\s: no.]*([A-Z0-9-]{6,30})/i,
  },
  {
    sender: /(tng|touch ?n ?go)/i,
    amount: /RM\s*([\d,]+(?:\.\d{2})?)/i,
    merchant: /(?:to|paid to)\s+([A-Z0-9 .&'-]{2,40})/i,
    reference: /(?:ref|reference|txn)[\s: no.]*([A-Z0-9-]{6,30})/i,
  },
  // Fallback: any sender with an RM amount.
  {
    sender: /.*/,
    amount: /RM\s*([\d,]+(?:\.\d{2})?)/i,
    merchant: /(?:to|paid to|at)\s+([A-Z0-9 .&'-]{2,40})/i,
    reference: /(?:ref|reference|txn)[\s: no.]*([A-Z0-9-]{6,30})/i,
  },
];

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response(null, { headers: CORS_HEADERS });
  }
  if (req.method !== "POST") {
    return json({ error: "method_not_allowed" }, 405);
  }

  if (!SECRET || req.headers.get("x-webhook-secret") !== SECRET) {
    return json({ error: "unauthorized" }, 401);
  }

  let email;
  try {
    email = await req.json();
  } catch {
    return json({ error: "invalid_json" }, 400);
  }

  const text = (email.text ?? "") + " " + (email.subject ?? "");
  const from = email.from ?? "";

  // Pick the first rule whose sender matches.
  const rule =
    BANK_RULES.find((r) => r.sender.test(from)) ??
    BANK_RULES[BANK_RULES.length - 1];

  const amountMatch = text.match(rule.amount);
  if (!amountMatch) {
    // Not a payment email — acknowledge and ignore.
    return json({ result: "no_amount_found" });
  }
  const amount = parseFloat(amountMatch[1].replace(/,/g, ""));
  const merchant = text.match(rule.merchant)?.[1]?.trim() ?? null;
  const reference = text.match(rule.reference)?.[1]?.trim() ?? null;

  // Resolve the app user from the receiving alias. Phase 3 wires a
  // proper alias → user_id table; for now the provider must include
  // user_email, and we look the user up by auth email.
  const userEmail = email.user_email;
  if (!userEmail) {
    return json({ error: "user_email_required" }, 400);
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
  if (!supabaseUrl || !serviceKey) {
    return json({ error: "service_key_not_configured" }, 500);
  }

  // Look up user id by email.
  const listRes = await fetch(
    `${supabaseUrl}/auth/v1/admin/users?email=${encodeURIComponent(userEmail)}`,
    { headers: { apikey: serviceKey, Authorization: `Bearer ${serviceKey}` } },
  );
  if (!listRes.ok) {
    return json({ error: "user_lookup_failed" }, 502);
  }
  const users = (await listRes.json())?.users ?? [];
  const userId = users[0]?.id;
  if (!userId) {
    return json({ error: "user_not_found" }, 404);
  }

  // Dedup hash: same shape the client computes for reference-id matches.
  const dedupHash = reference ? `ref:${reference}` : null;

  // Insert as pending (category OTHER) — user reviews/edits in the app.
  const insertRes = await fetch(`${supabaseUrl}/rest/v1/transactions`, {
    method: "POST",
    headers: {
      apikey: serviceKey,
      Authorization: `Bearer ${serviceKey}`,
      "Content-Type": "application/json",
      Prefer: "return=minimal",
    },
    body: JSON.stringify({
      id: crypto.randomUUID(),
      user_id: userId,
      type: "EXPENSE",
      amount_myr: amount,
      merchant_or_counterparty: merchant,
      category: "OTHER",
      source_channel: "EMAIL",
      reference_id: reference,
      dedup_hash: dedupHash,
      occurred_at: new Date().toISOString(),
      created_at: new Date().toISOString(),
      updated_at: new Date().toISOString(),
    }),
  });

  if (!insertRes.ok) {
    const body = await insertRes.text();
    // 409 on dedup unique index = already logged — not an error.
    if (insertRes.status === 409) {
      return json({ result: "duplicate_skipped" });
    }
    console.error("insert failed", insertRes.status, body);
    return json({ error: "insert_failed" }, 502);
  }

  return json({
    result: "logged",
    amount,
    merchant,
    reference,
  });
});

function json(payload, status = 200) {
  return new Response(JSON.stringify(payload), {
    status,
    headers: { ...CORS_HEADERS, "Content-Type": "application/json" },
  });
}
