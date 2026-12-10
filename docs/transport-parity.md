# Transport & Audio Provider Parity Matrix

## LLM Transports

| Provider / Endpoint | Preset | Default Wire Format | Reasoning Support |
| :--- | :--- | :--- | :--- |
| **OpenAI** | `.openAI(auth:model:)` | `.openResponses` (`POST /v1/responses`) | Summary + encrypted content |
| **OpenRouter** | `.openRouter(auth:model:appURL:appName:)` | `.openResponses` (stateless) | Multi-provider reasoning |
| **Baseten (Model APIs)** | `.baseten(auth:model:)` | `.openResponses` | Reasoning effort + items |
| **Baseten (Dedicated)** | `.basetenDedicated(modelID:auth:model:)` | `.chatCompletions` | `reasoning_content` / `<think>` |
| **Fireworks AI** | `.fireworks(auth:model:)` | `.openResponses` | Reasoning + tools |
| **DeepInfra** | `.deepInfra(auth:model:)` | `.chatCompletions` | `reasoning_content` / `<think>` |
| **Together AI** | `.together(auth:model:)` | `.openResponses` (stateless) | Reasoning items |
| **Groq** | `.groq(auth:model:)` | `.openResponses` | Reasoning items |
| **Cerebras** | `.cerebras(auth:model:)` | `.chatCompletions` | `reasoning_effort` |
| **xAI (Grok)** | `.xAI(auth:model:)` | `.openResponses` | Encrypted reasoning |
| **DeepSeek** | `.deepSeek(auth:model:)` | `.openResponses` | Reasoning items |
| **Mistral** | `.mistral(auth:model:)` | `.openResponses` | Reasoning items |
| **Gemini (OpenAI compat)** | `.geminiOpenAICompat(auth:model:)` | `.chatCompletions` | `reasoning_effort` |
| **Ollama / LM Studio** | `.ollama(...)` / `.lmStudio(...)` | `.openResponses` | Local reasoning |
| **Custom / Proxy** | `.proxy(baseURL:wireFormat:auth:model:backgroundRuns:)` | `.openResponses` (opt-in `.auto` fallback on `404`/`405`; opt-in background runs) | Both formats |
| **Anthropic (Native)** | `AnthropicMessagesTransport` (`OpenChatProviders`) | Native `POST /v1/messages` | Extended thinking |
| **Gemini (Native)** | `GeminiTransport` (`OpenChatProviders`) | Native `generateContent` | `thinkingLevel` for Gemini 3 and later, `thinkingBudget` for 1.x and 2.x |

### Background Runs (`ResumableChatTransport`)

Opt in with `ChatEndpoint.backgroundRuns` (default `false`). Supported by `OpenResponsesTransport` and by `AutoTransport` until it falls back to Chat Completions.

| Operation | Wire Format |
| :--- | :--- |
| Start | `POST /responses` with `"background": true`, `"store": true`, `"stream": true` (no `include: ["reasoning.encrypted_content"]`) |
| Resume | `GET /responses/{id}?stream=true[&starting_after={n}]`, `Accept: text/event-stream` |
| Cancel | `POST /responses/{id}/cancel` |
| Events | `response.queued`, `response.cancelled` (`finishReason: .cancelled`), `sequence_number` → `.sequence(n)` |
| Server-side approvals | `resolveApproval(runID:callID:decision:)`, not implemented by the built-in transports (`unsupportedEndpoint`) |

## Decoupled Speech-to-Text (STT) & Text-to-Speech (TTS)

Any `SpeechToTextProvider` can be paired independently with any `TextToSpeechProvider` (e.g., ElevenLabs STT + Groq TTS). Both accept the same `AuthProvider` (direct keys or backend proxy tokens).

| Provider | STT (`SpeechToTextProvider`) | TTS (`TextToSpeechProvider`) |
| :--- | :--- | :--- |
| **Apple On-Device** | `SpeechAnalyzer` / `DictationTranscriber` (iOS 26) | `AVSpeechSynthesizer` |
| **ElevenLabs** | `POST /v1/speech-to-text` (`scribe_v2` / `scribe_v1`) | `POST /v1/text-to-speech/{voice_id}` |
| **Groq** | `POST /openai/v1/audio/transcriptions` (`whisper-large-v3-turbo`) | `POST /openai/v1/audio/speech` (`canopylabs/orpheus-v1-english`) |
| **OpenAI** | `POST /v1/audio/transcriptions` (`gpt-4o-transcribe` / `whisper-1`) | `POST /v1/audio/speech` (`gpt-4o-mini-tts` / `tts-1`) |
| **Deepgram** | `POST /v1/listen` (`nova-3`) | — |
| **Cartesia** | — | `POST /tts/bytes` (`sonic-2`) |
| **Custom** | Custom `SpeechToTextProvider` conformance | Custom `TextToSpeechProvider` conformance |

## Reasoning effort

`ReasoningEffort` has Off, Minimal, Low, Medium, High, Extra (`xhigh`), and Max. Each `ModelDescriptor` lists the levels its model accepts in `reasoningEfforts`, its default in `defaultReasoningEffort`, and optional cautions in `effortWarnings`; the Model sheet shows only those levels.

| Transport | Field | Mapping |
| :--- | :--- | :--- |
| Open Responses | `reasoning.effort` | Level name as is |
| Chat Completions | `reasoning_effort` | Level name as is |
| Anthropic Messages (`.effort`, default) | `output_config.effort` | Minimal sends `low`; Off sends `thinking: {"type": "disabled"}` |
| Anthropic Messages (`.budgetTokens`) | `thinking.budget_tokens` | 2,048 / 8,192 / 24,576 / 32,000 tokens, for models before the effort parameter |
| Gemini 3 and later | `thinkingConfig.thinkingLevel` | Off and Minimal send `minimal`; Extra and Max send `xhigh` |
| Gemini 1.x and 2.x | `thinkingConfig.thinkingBudget` | 0 for Off, up to 32,768 tokens |

