// Supabase Edge Function: email-webhook
// POST /functions/v1/email-webhook
//
// Inbound email parser & webhook for Malaysian bank/FPX/e-wallet notification emails.
// Supports:
//   1. Webhook callers (Resend Inbound, Postmark, Cloudflare Email Workers) presenting
//      `x-webhook-secret: EMAIL_WEBHOOK_SECRET` + `user_email`.
//   2. Signed-in app users calling directly with `Authorization: Bearer <user_jwt>`
//      to test or parse forwarded email text securely.
//
// Parses Malaysian bank email formats (Maybank2u/MAE, CIMB/OCTO, TNG eWallet, GXBank,
// Grab, Shopee, Public Bank, RHB, Hong Leong), computes exact SHA-256 dedup_hash
// matching the Flutter client, applies learned merchant_rules, checks F4 self-transfers,
// and logs a pending-review transaction (`is_pending_review: true`).

const CORS_HEADERS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type, x-webhook-secret",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const SECRET = Deno.env.get("EMAIL_WEBHOOK_SECRET") ?? "";

interface BankRule {
  name: string;
  sender: RegExp;
  amount: RegExp;
  merchant: RegExp;
  reference: RegExp;
  paymentMethod: string;
}

const BANK_RULES: BankRule[] = [
  {
    name: "Maybank",
    sender: /maybank|mae/i,
    amount: /(?:RM|MYR)\s*([\d,]+(?:\.\d{2})?)/i,
    merchant: /(?:paid to|transfer to|to|at)\s+([A-Z0-9 .&'\/-]{2,50})/i,
    reference: /(?:ref(?:erence)?(?:\s*no\.?)?|txn\s*id)[\s:#]*([A-Z0-9-]{6,32})/i,
    paymentMethod: "DuitNow",
  },
  {
    name: "CIMB",
    sender: /cimb|octo/i,
    amount: /(?:RM|MYR)\s*([\d,]+(?:\.\d{2})?)/i,
    merchant: /(?:to|at|merchant|recipient)[\s:]+([A-Z0-9 .&'\/-]{2,50})/i,
    reference: /(?:ref(?:erence)?(?:\s*no\.?)?)[\s:#]*([A-Z0-9-]{6,32})/i,
    paymentMethod: "DuitNow",
  },
  {
    name: "TNG eWallet",
    sender: /(tng|touch ?n ?go)/i,
    amount: /(?:RM|MYR)\s*([\d,]+(?:\.\d{2})?)/i,
    merchant: /(?:paid to|to|merchant|at)\s+([A-Z0-9 .&'\/-]{2,50})/i,
    reference: /(?:ref(?:erence)?|txn|order\s*no\.?)[\s:#]*([A-Z0-9-]{6,32})/i,
    paymentMethod: "E-Wallet",
  },
  {
    name: "GXBank",
    sender: /gxbank/i,
    amount: /(?:RM|MYR)\s*([\d,]+(?:\.\d{2})?)/i,
    merchant: /(?:paid to|to|at|from)\s+([A-Z0-9 .&'\/-]{2,50})/i,
    reference: /(?:ref(?:erence)?|id)[\s:#]*([A-Z0-9-]{6,32})/i,
    paymentMethod: "DuitNow",
  },
  {
    name: "Grab",
    sender: /grab/i,
    amount: /(?:RM|MYR)\s*([\d,]+(?:\.\d{2})?)/i,
    merchant: /(?:paid to|order from|merchant|grabfood|grabcar|at)\s*:?\s*([A-Z0-9 .&'\/-]{2,50})/i,
    reference: /(?:booking|order|ref|receipt)[\s:#-]*([A-Z0-9-]{6,32})/i,
    paymentMethod: "E-Wallet",
  },
  {
    name: "Shopee",
    sender: /shopee/i,
    amount: /(?:RM|MYR)\s*([\d,]+(?:\.\d{2})?)/i,
    merchant: /(?:paid to|order|seller|shop)\s*:?\s*([A-Z0-9 .&'\/-]{2,50})/i,
    reference: /(?:order\s*sn|order\s*id|ref)[\s:#]*([A-Z0-9-]{6,32})/i,
    paymentMethod: "E-Wallet",
  },
  {
    name: "Public Bank",
    sender: /public\s*bank|pbengage|pbe/i,
    amount: /(?:RM|MYR)\s*([\d,]+(?:\.\d{2})?)/i,
    merchant: /(?:to|at|beneficiary)[\s:]+([A-Z0-9 .&'\/-]{2,50})/i,
    reference: /(?:ref(?:erence)?)[\s:#]*([A-Z0-9-]{6,32})/i,
    paymentMethod: "FPX",
  },
  {
    name: "RHB",
    sender: /\brhb\b/i,
    amount: /(?:RM|MYR)\s*([\d,]+(?:\.\d{2})?)/i,
    merchant: /(?:to|at|recipient)[\s:]+([A-Z0-9 .&'\/-]{2,50})/i,
    reference: /(?:ref(?:erence)?)[\s:#]*([A-Z0-9-]{6,32})/i,
    paymentMethod: "FPX",
  },
  {
    name: "Hong Leong",
    sender: /hong\s*leong|hlb/i,
    amount: /(?:RM|MYR)\s*([\d,]+(?:\.\d{2})?)/i,
    merchant: /(?:to|at|merchant)[\s:]+([A-Z0-9 .&'\/-]{2,50})/i,
    reference: /(?:ref(?:erence)?)[\s:#]*([A-Z0-9-]{6,32})/i,
    paymentMethod: "FPX",
  },
  {
    name: "Generic",
    sender: /.*/,
    amount: /(?:RM|MYR)\s*([\d,]+(?:\.\d{2})?)/i,
    merchant: /(?:paid to|transfer to|to|at|merchant)\s*:?\s*([A-Z0-9 .&'\/-]{2,50})/i,
    reference: /(?:ref(?:erence)?|txn|fpx|duitnow)[\s:# no.]*([A-Z0-9-]{6,32})/i,
    paymentMethod: "FPX",
  },
];

async function computeDedupHash(
  amountMyr: number,
  occurredAt: Date,
  referenceId: string | null,
): Promise<string> {
  const cleanRef = (referenceId ?? "").trim().toUpperCase();
  const normalizedAmount = amountMyr.toFixed(2);
  const bucket = Math.floor(occurredAt.getTime() / (5 * 60 * 1000));
  const payload = cleanRef.length > 0
    ? `ref:${cleanRef}|amt:${normalizedAmount}`
    : `bucket:${bucket}|amt:${normalizedAmount}`;
  const digest = await crypto.subtle.digest(
    "SHA-256",
    new TextEncoder().encode(payload),
  );
  return Array.from(new Uint8Array(digest))
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
}

function cleanMerchant(raw: string | null): string | null {
  if (!raw) return null;
  const cleaned = raw
    .replace(/\b(via|on|ref|reference|date|time|status)\b.*$/i, "")
    .replace(/\s+/g, " ")
    .trim();
  return cleaned.length >= 2 ? cleaned : null;
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response(null, { headers: CORS_HEADERS });
  }
  if (req.method !== "POST") {
    return json({ error: "method_not_allowed" }, 405);
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY") ?? serviceKey;
  if (!supabaseUrl || !serviceKey) {
    return json({ error: "service_key_not_configured" }, 500);
  }

  const webhookSecret = req.headers.get("x-webhook-secret") ?? "";
  const authHeader = req.headers.get("Authorization") ?? "";
  const isSecretValid = SECRET.length > 0 && webhookSecret === SECRET;

  let authenticatedUserId: string | null = null;
  let authenticatedUserEmail: string | null = null;

  if (!isSecretValid) {
    if (!authHeader.startsWith("Bearer ")) {
      return json({ error: "unauthorized" }, 401);
    }
    const userRes = await fetch(`${supabaseUrl}/auth/v1/user`, {
      headers: {
        apikey: anonKey,
        Authorization: authHeader,
      },
    });
    if (!userRes.ok) {
      return json({ error: "unauthorized" }, 401);
    }
    const userJson = await userRes.json();
    authenticatedUserId = userJson?.id ?? null;
    authenticatedUserEmail = userJson?.email ?? null;
    if (!authenticatedUserId) {
      return json({ error: "unauthorized" }, 401);
    }
  }

  let email;
  try {
    email = await req.json();
  } catch {
    return json({ error: "invalid_json" }, 400);
  }

  const text = `${email.subject ?? ""} ${email.text ?? ""}`.trim();
  const from = `${email.from ?? ""} ${email.subject ?? ""}`;
  if (!text) {
    return json({ error: "email_text_required" }, 400);
  }

  const rule =
    BANK_RULES.find((r) => r.sender.test(from)) ??
    BANK_RULES[BANK_RULES.length - 1];

  const amountMatch = text.match(rule.amount);
  if (!amountMatch) {
    return json({ result: "no_amount_found" });
  }

  const amount = parseFloat(amountMatch[1].replace(/,/g, ""));
  if (!Number.isFinite(amount) || amount <= 0) {
    return json({ result: "invalid_amount" });
  }

  const merchant = cleanMerchant(text.match(rule.merchant)?.[1] ?? null);
  const reference = text.match(rule.reference)?.[1]?.trim() ?? null;
  const isIncoming = /\b(received|credited|incoming|deposit|refund)\b/i.test(text);

  let userId = authenticatedUserId;
  let displayName: string | null = null;

  if (!userId) {
    const userEmail = (email.user_email ?? authenticatedUserEmail ?? "").trim();
    if (!userEmail) {
      return json({ error: "user_email_required" }, 400);
    }
    const profileRes = await fetch(
      `${supabaseUrl}/rest/v1/profiles?email=eq.${encodeURIComponent(userEmail)}&select=id,display_name&limit=1`,
      {
        headers: {
          apikey: serviceKey,
          Authorization: `Bearer ${serviceKey}`,
        },
      },
    );
    if (!profileRes.ok) {
      return json({ error: "user_lookup_failed" }, 502);
    }
    const profiles = await profileRes.json();
    userId = profiles?.[0]?.id ?? null;
    displayName = profiles?.[0]?.display_name ?? null;
    if (!userId) {
      return json({ error: "user_not_found" }, 404);
    }
  } else {
    const profileRes = await fetch(
      `${supabaseUrl}/rest/v1/profiles?id=eq.${encodeURIComponent(userId)}&select=display_name&limit=1`,
      {
        headers: {
          apikey: serviceKey,
          Authorization: `Bearer ${serviceKey}`,
        },
      },
    );
    if (profileRes.ok) {
      const profiles = await profileRes.json();
      displayName = profiles?.[0]?.display_name ?? null;
    }
  }

  // Look up learned category from merchant_rules
  let category = "OTHER";
  if (merchant) {
    const ruleRes = await fetch(
      `${supabaseUrl}/rest/v1/merchant_rules?user_id=eq.${encodeURIComponent(userId)}&deleted_at=is.null&select=merchant_pattern,category`,
      {
        headers: {
          apikey: serviceKey,
          Authorization: `Bearer ${serviceKey}`,
        },
      },
    );
    if (ruleRes.ok) {
      const rules = (await ruleRes.json()) as Array<{
        merchant_pattern: string;
        category: string;
      }>;
      const lower = merchant.toLowerCase();
      const matched = rules.find((r) =>
        lower.includes(r.merchant_pattern.toLowerCase()) ||
        r.merchant_pattern.toLowerCase().includes(lower),
      );
      if (matched) category = matched.category;
    }
  }

  // F4 check: does merchant/counterparty match owner's display_name or registered accounts?
  let suggestedType: "EXPENSE" | "INCOME" | "TRANSFER" = isIncoming ? "INCOME" : "EXPENSE";
  if (
    displayName &&
    displayName.trim().length >= 3 &&
    merchant &&
    merchant.toLowerCase().includes(displayName.trim().toLowerCase())
  ) {
    suggestedType = "TRANSFER";
    category = "TRANSFER";
  }

  const occurredAt = new Date();
  const dedupHash = await computeDedupHash(amount, occurredAt, reference);
  const nowIso = occurredAt.toISOString();

  // Check duplicate first (returns 200 duplicate_skipped cleanly)
  const dupRes = await fetch(
    `${supabaseUrl}/rest/v1/transactions?user_id=eq.${encodeURIComponent(userId)}&dedup_hash=eq.${encodeURIComponent(dedupHash)}&deleted_at=is.null&select=id&limit=1`,
    {
      headers: {
        apikey: serviceKey,
        Authorization: `Bearer ${serviceKey}`,
      },
    },
  );
  if (dupRes.ok) {
    const dups = await dupRes.json();
    if (Array.isArray(dups) && dups.length > 0) {
      return json({
        result: "duplicate_skipped",
        amount,
        merchant,
        reference,
      });
    }
  }

  const txType = suggestedType === "TRANSFER" ? "EXPENSE" : suggestedType;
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
      type: txType,
      amount_myr: amount,
      merchant_or_counterparty: merchant ?? `${rule.name} Email Alert`,
      category,
      source_channel: "EMAIL",
      payment_method: rule.paymentMethod,
      reference_id: reference,
      dedup_hash: dedupHash,
      is_pending_review: true,
      occurred_at: nowIso,
      created_at: nowIso,
      updated_at: nowIso,
    }),
  });

  if (!insertRes.ok) {
    const errBody = await insertRes.text();
    if (insertRes.status === 409) {
      return json({ result: "duplicate_skipped" });
    }
    console.error("insert failed", insertRes.status, errBody);
    return json({ error: "insert_failed", detail: errBody }, 502);
  }

  return json({
    result: "logged",
    amount,
    merchant,
    category,
    reference,
    bank: rule.name,
  });
});

function json(payload: unknown, status = 200) {
  return new Response(JSON.stringify(payload), {
    status,
    headers: { ...CORS_HEADERS, "Content-Type": "application/json" },
  });
}
