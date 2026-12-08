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
| **Custom / Proxy** | `.proxy(baseURL:wireFormat:auth:model:)` | `.openResponses` (opt-in `.auto` fallback on `404`/`405`) | Both formats |
| **Anthropic (Native)** | `AnthropicMessagesTransport` (`OpenChatProviders`) | Native `POST /v1/messages` | Extended thinking |
| **Gemini (Native)** | `GeminiTransport` (`OpenChatProviders`) | Native `generateContent` | Thinking budget |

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
