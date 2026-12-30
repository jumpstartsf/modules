// Asks the client's GitHub access app (github.com/jumpstartsf/github-access-app) in the
// management account. It decides what this may have, and its key never leaves it.

const NOT_YET = "Your GitHub access app doesn't let the SIEM in yet. Apply foundation/github-access, then foundation/logs";
const refused = (e) => /^AccessDenied|^ResourceNotFound/.test(e?.name ?? "");

export const access = (at, { signIn, invoke }) => ({
  async ask(name, what = {}) {
    if (!at) throw new Error(NOT_YET);
    let answer;
    try {
      answer = await invoke(await signIn(at.role), at.functions[name], what);
    } catch (e) {
      // AWS says no until the app's stack lists this, and never says why.
      if (refused(e)) throw new Error(NOT_YET);
      throw new Error(`Your GitHub access app failed: ${String(e?.message ?? e)}`);
    }
    if (answer?.refused) throw new Error(`Your GitHub access app refused: ${answer.refused}`);
    return answer;
  },
});
