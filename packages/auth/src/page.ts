// The built-in sign-in page. An app can have its own instead (loginPage): it
// calls the same /auth routes as the script here.
const text = (s: string) => s.replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`);

/** What ?error= on the sign-in page means. */
export const ERRORS: Record<string, string> = {
  cancelled: "Sign-in was cancelled.",
  expired: "That sign-in took too long, or started in another browser. Try again.",
  failed: "Google didn't accept the sign-in. Try again.",
  unverified: "Google can't confirm this address is still yours. Sign in with a code by email instead.",
};

export function loginPage(o: { app: string; google: boolean; email: boolean; back: string; error: string | null }): Response {
  const nonce = crypto.randomUUID();
  const error = (o.error && Object.hasOwn(ERRORS, o.error) && ERRORS[o.error]) || "";
  const html = `<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>Sign in to ${text(o.app)}</title>
<style nonce="${nonce}">
:root { color-scheme: light dark; font: 16px/1.5 system-ui, sans-serif }
body { display: grid; min-height: 100vh; margin: 0; place-items: center }
main { box-sizing: border-box; width: min(22rem, 100%); padding: 1.5rem }
h1 { font-size: 1.4rem; margin: 0 0 1.25rem }
form, main > a { display: grid; gap: .5rem; margin: 0 0 1rem }
input, button, main > a { box-sizing: border-box; width: 100%; padding: .65rem .8rem; border: 1px solid #8888; border-radius: .5rem; font: inherit; text-align: center }
input { text-align: left }
button { background: #1a56db; border-color: #1a56db; color: #fff; cursor: pointer }
main > a { color: inherit; text-decoration: none }
[hidden] { display: none }
#error { color: light-dark(#b42318, #ff9c92) }
</style></head><body><main>
<h1>Sign in to ${text(o.app)}</h1>
<p id="error" role="alert"${error ? "" : " hidden"}>${text(error)}</p>
${o.google ? `<a href="/auth/google?return=${text(encodeURIComponent(o.back))}">Continue with Google</a>` : ""}
${o.email ? `<form id="ask"><label for="email">Email</label><input id="email" type="email" autocomplete="email" required maxlength="254"><button>Email me a code</button></form>
<form id="enter" hidden><label for="code">Enter the code we sent to <strong id="to"></strong></label><input id="code" autocomplete="one-time-code" autocapitalize="characters" spellcheck="false" required maxlength="12"><button>Sign in</button></form>` : ""}
</main>${o.email ? `<script nonce="${nonce}">
const $ = (id) => document.getElementById(id);
async function post(path, body, form) {
  const button = form.querySelector("button");
  button.disabled = true;
  $("error").hidden = true;
  try {
    const r = await fetch(path, { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify(body) });
    if (r.ok) return true;
    $("error").textContent = (await r.json().catch(() => ({}))).error ?? "Something went wrong. Try again.";
  } catch { $("error").textContent = "We couldn't reach the server. Try again."; } finally { button.disabled = false; }
  $("error").hidden = false;
  return false;
}
$("ask").addEventListener("submit", async (e) => {
  e.preventDefault();
  if (!await post("/auth/email", { email: $("email").value }, e.target)) return;
  $("to").textContent = $("email").value;
  $("ask").hidden = true;
  $("enter").hidden = false;
  $("code").focus();
});
$("enter").addEventListener("submit", async (e) => {
  e.preventDefault();
  if (await post("/auth/email/verify", { code: $("code").value }, e.target)) location.assign(${JSON.stringify(o.back).replace(/</g, "\\u003c")});
});
</script>` : ""}</body></html>`;
  return new Response(html, {
    headers: {
      "content-type": "text/html; charset=utf-8", "cache-control": "no-store", "referrer-policy": "same-origin", "x-content-type-options": "nosniff",
      "content-security-policy": `default-src 'none'; style-src 'nonce-${nonce}'; script-src 'nonce-${nonce}'; connect-src 'self'; form-action 'self'; base-uri 'none'; frame-ancestors 'none'`,
    },
  });
}
