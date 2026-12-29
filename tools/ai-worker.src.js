// Source of docs/ai-worker.js. Rebuild with: npm install && npm run worker
import { MLCEngine, prebuiltAppConfig, hasModelInCache } from '@mlc-ai/web-llm';
const IDS = { quick: 'Qwen2.5-Coder-1.5B-Instruct', smart: 'Qwen2.5-Coder-3B-Instruct' };
let engine = null;
self.onmessage = async ({ data: d }) => {
  try {
    if (d.load) {
      const gpu = await navigator.gpu?.requestAdapter(); if (!gpu) throw new Error('No graphics device'); const id = `${IDS[d.load]}-${gpu.features.has('shader-f16') ? 'q4f16_1' : 'q4f32_1'}-MLC`;
      const appConfig = { ...prebuiltAppConfig, model_list: prebuiltAppConfig.model_list.filter((m) => m.model_id === id).map((m) => ({ ...m, overrides: { ...m.overrides, context_window_size: 8192 } })) }, fresh = !(await hasModelInCache(id, appConfig).catch(() => false));
      engine = new MLCEngine({ appConfig, logLevel: 'WARN', initProgressCallback: (r) => self.postMessage({ load: { pc: Math.round(r.progress * 100), fresh: fresh && /fetch/i.test(r.text) } }) }); await engine.reload(id); self.postMessage({ ready: true });
    } else if (d.ask) {
      let all = ''; for await (const c of await engine.chat.completions.create({ messages: d.ask, stream: true, temperature: 0.2, top_p: 0.9, max_tokens: 2600 })) { all += c.choices[0]?.delta?.content || ''; self.postMessage({ text: all }); } self.postMessage({ done: all || ' ' });
    } else if (d.stop) await engine?.interruptGenerate();
  } catch (e) { self.postMessage({ error: String(e?.message || e) }); }
};
