export function redactSecrets(input) {
  return String(input || "")
    .replace(/key=[^&\s"']+/gi, "key=[REDACTED]")
    .replace(/Bearer\s+[A-Za-z0-9._\-]+/gi, "Bearer [REDACTED]")
    .replace(/sk-[A-Za-z0-9_\-]{12,}/g, "sk-[REDACTED]")
    .replace(/AIza[0-9A-Za-z_\-]{20,}/g, "AIza[REDACTED]");
}

export function classifyHttpStatus(status) {
  if (status === 401 || status === 403) return "AUTH_ERROR";
  if (status === 400 || status === 404) return "CONFIG_ERROR";
  if (status === 429) return "QUOTA_ERROR";
  if (status >= 500 && status <= 599) return "UPSTREAM_ERROR";
  return "API_ERROR";
}

export function extractSafeErrorSnippet(rawBody, fallbackStatus) {
  if (!rawBody || typeof rawBody !== "object") {
    return `HTTP ${fallbackStatus}`;
  }
  const msg =
    rawBody?.error?.message ||
    rawBody?.message ||
    JSON.stringify(rawBody);
  const redacted = redactSecrets(msg);
  return redacted.length > 300 ? `${redacted.slice(0, 297)}...` : redacted;
}
