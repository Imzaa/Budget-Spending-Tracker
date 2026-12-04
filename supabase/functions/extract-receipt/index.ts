// Supabase Edge Function: extract-receipt
// POST /functions/v1/extract-receipt
// Modes:
//   1. mode = "receipt" (default): { image_base64: string, mime_type: string }
//   2. mode = "statement": { mode: "statement", document_base64: string, mime_type: "application/pdf" }
// Auth: requires the caller's Supabase JWT (Authorization: Bearer <jwt>).
//
// Calls the Gemini Interactions API (`gemini-3.5-flash-lite`, `store: false`)
// with a strict JSON response_format schema and returns structured data for
// human-in-the-loop confirmation.

const CORS_HEADERS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const GEMINI_MODEL = "gemini-3.5-flash-lite";
const INTERACTIONS_URL = "https://generativelanguage.googleapis.com/v1/interactions";
const GEMINI_API_KEY = Deno.env.get("GEMINI_API_KEY") ?? "";

const receiptSchema = {
  type: "object",
  properties: {
    kind: {
      type: "string",
      enum: ["RECEIPT", "TRANSFER_CONFIRMATION", "PAYMENT_CONFIRMATION", "UNKNOWN"],
    },
    merchant_or_counterparty: { type: "string" },
    amount_myr: { type: "number" },
    occurred_at: { type: "string", description: "ISO 8601; empty if not found" },
    reference_id: { type: "string", description: "DuitNow/FPX transaction reference" },
    source_institution: { type: "string", description: "Bank or e-wallet shown in a screenshot" },
    payment_method: {
      type: "string",
      description: "DuitNow QR | FPX | Card | E-Wallet | Bank Transfer | Cash",
    },
    sender_name: { type: "string", description: "Sender account holder name if shown" },
    receiver_name: { type: "string", description: "Recipient account holder name if shown" },
    transfer_subtype: {
      type: "string",
      description: "DuitNow | IBG/InstaPay | E-Wallet Top-Up | Same-Bank",
    },
    suggested_type: { type: "string", enum: ["EXPENSE", "INCOME", "TRANSFER"] },
    suggested_category: { type: "string" },
    line_items: {
      type: "array",
      items: {
        type: "object",
        properties: {
          description: { type: "string" },
          amount: { type: "number" },
        },
        required: ["description", "amount"],
      },
    },
    sst_amount: { type: "number" },
    service_charge_amount: { type: "number" },
    confidence: { type: "number", description: "0.0 - 1.0 overall extraction confidence" },
  },
  required: ["kind", "amount_myr", "suggested_type", "confidence"],
};

const statementSchema = {
  type: "object",
  properties: {
    institution: { type: "string" },
    rows: {
      type: "array",
      items: {
        type: "object",
        properties: {
          date: { type: "string", description: "YYYY-MM-DD" },
          description: { type: "string" },
          amount: { type: "number" },
          direction: { type: "string", enum: ["IN", "OUT"] },
        },
        required: ["date", "description", "amount", "direction"],
      },
    },
  },
  required: ["rows"],
};

const RECEIPT_PROMPT = `You are a receipt parser for Malaysian personal finance tracking.
Analyze this image (a physical receipt photo, a DuitNow/bank/e-wallet payment
confirmation screenshot, or an inter-account transfer confirmation).
Amounts are in Malaysian Ringgit (RM/MYR). Text may mix English and Bahasa Melayu.
Rules:
- amount_myr is the FINAL TOTAL paid (including SST/service charge), not a subtotal.
- For transfer confirmations where sender and receiver appear to be the same
  person (same name or own wallet top-up), set suggested_type to TRANSFER.
- Extract sender_name, receiver_name, payment_method, and transfer_subtype when visible.
- reference_id: any DuitNow / FPX / transaction reference number.
- suggested_category: pick from FOOD, TRANSPORT, SHOPPING, BILLS, ENTERTAINMENT,
  GROCERIES, HEALTH, SALARY, TRANSFER, OTHER.
- Set confidence honestly (0.0 to 1.0); below 0.8 the app will ask the user to verify every field.
Return only the structured JSON.`;

const STATEMENT_PROMPT = `You are a Malaysian bank statement PDF parser (Maybank2u, CIMB Clicks, TNG eWallet, GXBank, Public Bank, RHB, Hong Leong).
Extract every transaction row from this PDF bank or e-wallet statement.
Rules:
- date must be formatted YYYY-MM-DD.
- amount must be a positive number (MYR).
- direction must be "IN" for credits/deposits/money received, and "OUT" for debits/payments/withdrawals.
- Skip opening/closing balance summary rows and page headers.
Return only the structured JSON.`;

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response(null, { headers: CORS_HEADERS });
  }
  if (req.method !== "POST") {
    return json({ error: "method_not_allowed" }, 405);
  }

  // Require a signed-in user — extraction is per-user, billed to the project.
  const authHeader = req.headers.get("Authorization") ?? "";
  if (!authHeader.startsWith("Bearer ")) {
    return json({ error: "unauthorized" }, 401);
  }

  if (!GEMINI_API_KEY) {
    return json({ error: "gemini_api_key_not_configured" }, 500);
  }

  let body;
  try {
    body = await req.json();
  } catch {
    return json({ error: "invalid_json" }, 400);
  }

  const mode = body?.mode === "statement" ? "statement" : "receipt";
  let inputBlocks: unknown[];
  let schema: Record<string, unknown>;

  if (mode === "statement") {
    const { document_base64, mime_type } = body ?? {};
    if (typeof document_base64 !== "string" || document_base64.length < 100) {
      return json({ error: "document_base64_required" }, 400);
    }
    inputBlocks = [
      { type: "text", text: STATEMENT_PROMPT },
      {
        type: "document",
        data: document_base64,
        mime_type: mime_type ?? "application/pdf",
      },
    ];
    schema = statementSchema;
  } else {
    const { image_base64, mime_type } = body ?? {};
    if (typeof image_base64 !== "string" || image_base64.length < 100) {
      return json({ error: "image_base64_required" }, 400);
    }
    inputBlocks = [
      { type: "text", text: RECEIPT_PROMPT },
      {
        type: "image",
        data: image_base64,
        mime_type: mime_type ?? "image/jpeg",
      },
    ];
    schema = receiptSchema;
  }

  const geminiRes = await fetch(INTERACTIONS_URL, {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      "x-goog-api-key": GEMINI_API_KEY,
    },
    body: JSON.stringify({
      model: GEMINI_MODEL,
      store: false,
      input: inputBlocks,
      response_format: {
        type: "text",
        mime_type: "application/json",
        schema,
      },
    }),
  });

  if (!geminiRes.ok) {
    const text = await geminiRes.text();
    console.error("gemini error", geminiRes.status, text);
    return json(
      { error: "gemini_upstream_error", status: geminiRes.status, detail: text },
      502,
    );
  }

  const interaction = await geminiRes.json();
  const rawText = extractOutputText(interaction);
  if (!rawText) {
    console.error("gemini empty interaction", JSON.stringify(interaction));
    return json({ error: "gemini_empty_response" }, 502);
  }

  let parsed;
  try {
    parsed = JSON.parse(rawText);
  } catch {
    return json({ error: "gemini_unparseable_response", raw: rawText }, 502);
  }

  if (mode === "statement") {
    return json({ statement: parsed });
  }
  return json({ extracted: parsed });
});

function extractOutputText(interaction: Record<string, unknown>): string {
  const steps = Array.isArray(interaction?.steps) ? interaction.steps : [];
  for (let i = steps.length - 1; i >= 0; i--) {
    const step = steps[i] as Record<string, unknown>;
    if (step?.type !== "model_output") continue;
    const content = Array.isArray(step?.content) ? step.content : [];
    const texts = content
      .filter((c: Record<string, unknown>) => c?.type === "text" && typeof c?.text === "string")
      .map((c: Record<string, unknown>) => c.text as string);
    if (texts.length > 0) {
      return texts.join("");
    }
  }
  return "";
}

function json(payload: unknown, status = 200) {
  return new Response(JSON.stringify(payload), {
    status,
    headers: { ...CORS_HEADERS, "Content-Type": "application/json" },
  });
}
