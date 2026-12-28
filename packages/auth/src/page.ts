// The built-in pages: signing in, and answering invitations. An app can have its
// own sign-in page instead (loginPage): it calls the same /auth routes as here.
import type { Invitation } from "./store.ts";

const text = (s: string) => s.replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`);

/** What ?error= on the sign-in page means. */
export const ERRORS: Record<string, string> = {
  cancelled: "Sign-in was cancelled.",
  expired: "That sign-in took too long, or started in another browser. Try again.",
  failed: "Google didn't accept the sign-in. Try again.",
  unverified: "Google can't confirm this address is still yours. Sign in with a code by email instead.",
};

/** A page with one script, and nothing else that can run. */
function page(o: { title: string; error?: string; body: string; script: string }): Response {
  const nonce = crypto.randomUUID();
  const html = `<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>${text(o.title)}</title>
<style nonce="${nonce}">
:root { color-scheme: light dark; font: 16px/1.5 system-ui, sans-serif }
body { display: grid; min-height: 100vh; margin: 0; place-items: center }
main { box-sizing: border-box; width: min(22rem, 100%); padding: 1.5rem }
h1 { font-size: 1.4rem; margin: 0 0 1.25rem }
form, section, main > a { display: grid; gap: .5rem; margin: 0 0 1rem }
input, button, main > a { box-sizing: border-box; width: 100%; padding: .65rem .8rem; border: 1px solid #8888; border-radius: .5rem; font: inherit; text-align: center }
input { text-align: left }
button { background: #1a56db; border-color: #1a56db; color: #fff; cursor: pointer }
button.quiet { background: none; border-color: #8888; color: inherit }
section p { margin: 0; overflow-wrap: anywhere }
main > a { color: inherit; text-decoration: none }
[hidden] { display: none }
#error { color: light-dark(#b42318, #ff9c92) }
</style></head><body><main>
<h1>${text(o.title)}</h1>
<p id="error" role="alert"${o.error ? "" : " hidden"}>${text(o.error ?? "")}</p>
${o.body}
</main>${o.script ? `<script nonce="${nonce}">
const $ = (id) => document.getElementById(id);
async function post(path, body, form) {
  const buttons = form.querySelectorAll("button");
  buttons.forEach((b) => { b.disabled = true; });
  $("error").hidden = true;
  try {
    const r = await fetch(path, { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify(body) });
    const answer = await r.json().catch(() => ({}));
    if (r.ok) return answer;
    $("error").textContent = answer.error ?? "Something went wrong. Try again.";
  } catch { $("error").textContent = "We couldn't reach the server. Try again."; } finally { buttons.forEach((b) => { b.disabled = false; }); }
  $("error").hidden = false;
  return null;
}
${o.script}
</script>` : ""}</body></html>`;
  return new Response(html, {
    headers: {
      "content-type": "text/html; charset=utf-8", "cache-control": "no-store", "referrer-policy": "same-origin", "x-content-type-options": "nosniff",
      "content-security-policy": `default-src 'none'; style-src 'nonce-${nonce}'; script-src 'nonce-${nonce}'; connect-src 'self'; form-action 'self'; base-uri 'none'; frame-ancestors 'none'`,
    },
  });
}
const js = (v: unknown) => JSON.stringify(v).replace(/</g, "\\u003c");

export function loginPage(o: { app: string; google: boolean; email: boolean; back: string; error: string | null }): Response {
  return page({
    title: `Sign in to ${o.app}`,
    error: (o.error && Object.hasOwn(ERRORS, o.error) && ERRORS[o.error]) || "",
    body: `${o.google ? `<a href="/auth/google?return=${text(encodeURIComponent(o.back))}">Continue with Google</a>` : ""}
${o.email ? `<form id="ask"><label for="email">Email</label><input id="email" type="email" autocomplete="email" required maxlength="254"><button>Email me a code</button></form>
<form id="enter" hidden><label for="code">Enter the code we sent to <strong id="to"></strong></label><input id="code" autocomplete="one-time-code" autocapitalize="characters" spellcheck="false" required maxlength="12"><button>Sign in</button></form>` : ""}`,
    script: o.email ? `$("ask").addEventListener("submit", async (e) => {
  e.preventDefault();
  if (!await post("/auth/email", { email: $("email").value }, e.target)) return;
  $("to").textContent = $("email").value;
  $("ask").hidden = true;
  $("enter").hidden = false;
  $("code").focus();
});
$("enter").addEventListener("submit", async (e) => {
  e.preventDefault();
  const done = await post("/auth/email/verify", { code: $("code").value, return: ${js(o.back)} }, e.target);
  if (done) location.assign(done.next);
});` : "",
  });
}

/** Asks someone whether they want to join the companies that invited them. */
export function invitationsPage(o: { app: string; email: string; list: Invitation[]; back: string }): Response {
  return page({
    title: o.list.length === 1 ? "You have an invitation" : "You have invitations",
    body: `${o.list.map((i) => `<section data-id="${text(i.company.id)}"><p><strong>${text(i.from)}</strong> invited you to join <strong>${text(i.company.name)}</strong> on ${text(o.app)}. If you don't know them, say no.</p>
<button data-do="accept">Join</button><button data-do="decline" class="quiet">No thanks</button></section>`).join("\n")}
<a href="${text(o.back)}">Decide later</a>`,
    script: `for (const s of document.querySelectorAll("section")) s.addEventListener("click", async (e) => {
  const what = e.target.dataset.do;
  if (!what || !await post("/auth/invitations/" + what, { id: s.dataset.id }, s)) return;
  s.remove();
  if (!document.querySelector("section")) location.assign(${js(o.back)});
});`,
  });
}
