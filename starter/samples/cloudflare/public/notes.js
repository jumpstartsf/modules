const form = document.querySelector("form");
const list = document.querySelector("ul");

async function show() {
  const notes = await (await fetch("/notes")).json();
  list.replaceChildren(
    ...notes.map((note) =>
      Object.assign(document.createElement("li"), { textContent: note.text }),
    ),
  );
}

form.addEventListener("submit", async (event) => {
  event.preventDefault();
  const text = new FormData(form).get("text");
  await fetch("/notes", {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ text }),
  });
  form.reset();
  await show();
});

await show();
