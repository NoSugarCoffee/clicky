const baseURL = "https://openrouter.ai/api/v1";

export interface OpenRouterConfig {
  OPENROUTER_API_KEY?: string;
  OPENROUTER_TRANSCRIPTION_MODEL?: string;
  OPENROUTER_TTS_MODEL?: string;
  OPENROUTER_TTS_VOICE?: string;
}

const chatModels = new Map([
  ["claude-sonnet-4-6", "anthropic/claude-sonnet-4.6"],
  ["claude-opus-4-6", "anthropic/claude-opus-4.6"],
]);

function errorResponse(message: string, status: number): Response {
  return Response.json({ error: message }, { status });
}

async function readJSON(request: Request): Promise<unknown> {
  if (request.headers.get("content-type")?.split(";")[0].trim() !== "application/json") {
    return null;
  }

  return request.json().catch(() => null);
}

function sendJSON(path: string, apiKey: string, payload: object): Promise<Response> {
  return fetch(`${baseURL}${path}`, {
    method: "POST",
    headers: {
      authorization: `Bearer ${apiKey}`,
      "content-type": "application/json",
    },
    body: JSON.stringify(payload),
  });
}

export async function openRouterChat(request: Request, apiKey: string): Promise<Response> {
  const body = await readJSON(request) as { model?: string } | null;
  const model = body?.model && chatModels.get(body.model);
  if (!model) {
    return errorResponse("Expected a Clicky chat request with a supported Claude model.", 400);
  }

  return sendJSON("/messages", apiKey, { ...body, model });
}

export async function openRouterSpeech(
  request: Request,
  apiKey: string,
  config: OpenRouterConfig,
): Promise<Response> {
  const body = await readJSON(request) as { text?: string } | null;
  if (typeof body?.text !== "string" || !body.text.trim()) {
    return errorResponse("Expected JSON with nonempty text to speak.", 400);
  }

  return sendJSON("/audio/speech", apiKey, {
    model: config.OPENROUTER_TTS_MODEL || "elevenlabs/eleven-flash-v2.5",
    voice: config.OPENROUTER_TTS_VOICE || "george",
    input: body.text,
    response_format: "mp3",
  });
}

export async function openRouterTranscription(
  request: Request,
  apiKey: string,
  config: OpenRouterConfig,
): Promise<Response> {
  if (request.headers.get("content-type") !== "audio/wav") {
    return errorResponse("Expected a WAV recording.", 415);
  }

  const recording = await request.blob();
  if (!recording.size) {
    return errorResponse("The WAV recording is empty.", 400);
  }

  const form = new FormData();
  form.set("model", config.OPENROUTER_TRANSCRIPTION_MODEL || "openai/whisper-large-v3-turbo");
  form.set("file", recording, "voice-input.wav");

  return fetch(`${baseURL}/audio/transcriptions`, {
    method: "POST",
    headers: { authorization: `Bearer ${apiKey}` },
    body: form,
  });
}
