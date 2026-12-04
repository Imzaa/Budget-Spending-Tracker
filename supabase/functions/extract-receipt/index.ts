// Supabase Edge Function: extract-receipt
// POST /functions/v1/extract-receipt
// Body: { image_base64: string, mime_type: string }
// Auth: requires the caller's Supabase JWT (Authorization header).
//
// Calls Gemini multimodal API with a strict JSON response schema and
// returns the extracted receipt fields for the human-in-the-loop
// confirmation screen. Never writes to the database — the client saves
// the confirmed transaction.

const CORS_HEADERS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const GEMINI_MODEL = "gemini-2.5-flash";
const GEMINI_API_KEY = Deno.env.get("GEMINI_API_KEY") ?? "";

// Structured extraction schema — the contract between the AI and the app.
const responseSchema = {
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

const PROMPT = `You are a receipt parser for Malaysian personal finance tracking.
Analyze this image (a physical receipt photo, a DuitNow/bank/e-wallet payment
confirmation screenshot, or an inter-account transfer confirmation).
Amounts are in Malaysian Ringgit (RM/MYR). Text may mix English and Bahasa Melayu.
Rules:
- amount_myr is the FINAL TOTAL paid (including SST/service charge), not a subtotal.
- For transfer confirmations where sender and receiver appear to be the same
  person (same name), set suggested_type to TRANSFER.
- reference_id: any DuitNow / FPX / transaction reference number.
- suggested_category: pick from FOOD, TRANSPORT, SHOPPING, BILLS, ENTERTAINMENT,
  GROCERIES, HEALTH, TRANSFER, OTHER.
- Set confidence honestly; below 0.8 the app will ask the user to verify every field.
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
  const { image_base64, mime_type } = body ?? {};
  if (typeof image_base64 !== "string" || image_base64.length < 100) {
    return json({ error: "image_base64_required" }, 400);
  }

  const url =
    `https://generativelanguage.googleapis.com/v1beta/models/${GEMINI_MODEL}:generateContent`;

  const geminiRes = await fetch(url, {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      "x-goog-api-key": GEMINI_API_KEY,
    },
    body: JSON.stringify({
      contents: [
        {
          parts: [
            { text: PROMPT },
            { inline_data: { mime_type: mime_type ?? "image/jpeg", data: image_base64 } },
          ],
        },
      ],
      generationConfig: {
        responseMimeType: "application/json",
        responseSchema,
      },
    }),
  });

  if (!geminiRes.ok) {
    const text = await geminiRes.text();
    console.error("gemini error", geminiRes.status, text);
    return json({ error: "gemini_upstream_error", status: geminiRes.status }, 502);
  }

  const gemini = await geminiRes.json();
  const rawText = gemini?.candidates?.[0]?.content?.parts?.[0]?.text;
  if (!rawText) {
    return json({ error: "gemini_empty_response" }, 502);
  }

  let extracted;
  try {
    extracted = JSON.parse(rawText);
  } catch {
    return json({ error: "gemini_unparseable_response", raw: rawText }, 502);
  }

  return json({ extracted });
});

function json(payload, status) {
  return new Response(JSON.stringify(payload), {
    status,
    headers: { ...CORS_HEADERS, "Content-Type": "application/json" },
  });
}
