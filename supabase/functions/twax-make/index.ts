// Twaxitivity game maker. Runs on Supabase, so the Claude API key never reaches a browser.
// Needs one secret: ANTHROPIC_API_KEY.
import Anthropic from "npm:@anthropic-ai/sdk";

const cors = { "Access-Control-Allow-Origin": "*", "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type" };
const say = (error: string, status = 400) => Response.json({ error }, { status, headers: cors });

const SYSTEM = `You make small browser games for Twaxitivity, a game site used by kids and teens.
Reply with one short friendly sentence, then the complete game as a single HTML file inside one \`\`\`html code block, and nothing after it.

The game runs in a locked-down frame, so:
- Everything goes in the one file: inline CSS and JavaScript only. No outside scripts, fonts, images or network requests. Draw with canvas, CSS, SVG or emoji, and make sound with Web Audio.
- localStorage does not work. To save progress call Twax.save(anyJsonValue). To read it, use const data = await Twax.load(), which gives null the first time. Twax.player is the player's username. Twax is already defined; do not define it.
- Fit any window size, and support both keyboard and touch.
- Show how to play, and let people restart.

Keep it complete, polished and under about 600 lines. Finish the whole file. Keep content fine for all ages: if asked for something that is not, make a friendly version instead. When given an existing game and a change, return the whole updated file.`;

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  const key = Deno.env.get("ANTHROPIC_API_KEY");
  if (!key) return say("The AI isn't set up yet. The owner needs to add an API key.", 503);
  const { prompt, html } = await req.json().catch(() => ({}));
  if (typeof prompt !== "string" || !prompt.trim() || prompt.length > 4000) return say("Describe your game in up to 4,000 characters.");
  if (html != null && (typeof html !== "string" || html.length > 200_000)) return say("This game is too big for the AI to edit.");

  // The database checks who is asking and counts the try against their daily limit.
  const gate = await fetch(`${Deno.env.get("SUPABASE_URL")}/rest/v1/rpc/twax`, { method: "POST", headers: { "Content-Type": "application/json", apikey: req.headers.get("apikey") ?? Deno.env.get("SUPABASE_ANON_KEY") ?? "", Authorization: req.headers.get("Authorization") ?? "" }, body: JSON.stringify({ action: "ai_start", body: {} }) });
  const pass = await gate.json().catch(() => null);
  if (!gate.ok || !pass?.ok) return say(pass?.message ?? "Log in first.", 403);

  const client = new Anthropic({ apiKey: key });
  const text = new TextEncoder();
  const abort = new AbortController();
  const out = new ReadableStream({
    async start(ctl) {
      const send = (o: unknown) => { try { ctl.enqueue(text.encode(JSON.stringify(o) + "\n")); } catch { /* reader left */ } };
      const alive = setInterval(() => send({ wait: true }), 5000);
      try {
        const stream = client.beta.messages.stream({
          model: "claude-opus-5-6",
          max_tokens: 64000,
          output_config: { effort: "low" }, // Supabase stops a function after a few minutes, so keep it quick.
          betas: ["server-side-fallback-2026-07-01"],
          fallbacks: "default",
          system: SYSTEM,
          messages: [{ role: "user", content: html ? `Here is my game:\n\`\`\`html\n${html}\n\`\`\`\n\nChange it like this: ${prompt}` : prompt }],
        }, { signal: abort.signal });
        for await (const e of stream) if (e.type === "content_block_delta" && e.delta.type === "text_delta") send({ text: e.delta.text });
        const stop = (await stream.finalMessage()).stop_reason;
        send(stop === "end_turn" ? { done: true } : { error: stop === "refusal" ? "The AI wouldn't make that one. Try a different idea." : "The game got too long and was cut off. Ask for something smaller." });
      } catch (e) {
        console.error(e);
        send({ error: e instanceof Anthropic.RateLimitError ? "The AI is busy. Try again in a minute." : e instanceof Anthropic.AuthenticationError ? "The AI key isn't working. Tell the owner." : "The AI stopped working. Try again." });
      } finally { clearInterval(alive); try { ctl.close(); } catch { /* already closed */ } }
    },
    cancel() { abort.abort(); },
  });
  return new Response(out, { headers: { ...cors, "Content-Type": "application/x-ndjson" } });
});
