// Every number that can be changed without touching code is read from the environment here.
const int = (name, fallback) => {
  const n = Number.parseInt(process.env[name] ?? '', 10);
  return Number.isFinite(n) && n >= 0 ? n : fallback;
};
export const limits = () => ({
  enabled: process.env.DEBRIEF_ENABLED !== '0',          // kill switch: set DEBRIEF_ENABLED=0
  perInstallPerMonth: int('LIMIT_PER_INSTALL_MONTH', 30), // requests per device per calendar month; a long note is read in parts and uses one per part
  perDay: int('LIMIT_PER_DAY', 500),                      // debriefs per day, all devices
  maxBodyBytes: int('LIMIT_BODY_BYTES', 64 * 1024),
  maxPromptChars: int('LIMIT_PROMPT_CHARS', 40_000),
  maxAnswerTokens: int('LIMIT_ANSWER_TOKENS', 800),
});
// The model is fixed here, never taken from the app, so a copy of the app cannot pick a dearer one.
export const model = () => process.env.DEBRIEF_MODEL || 'anthropic/claude-haiku-5.5';
export const upstreamUrl = () => process.env.OPENROUTER_URL || 'https://openrouter.ai/api/v1/chat/completions';
