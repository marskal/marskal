const { invoke } = window.__TAURI__.core;
const { listen } = window.__TAURI__.event;
const { getCurrentWindow, LogicalSize } = window.__TAURI__.window;

const PANEL_WIDTH = 440;

const signin = document.querySelector("#signin");
const signInForm = document.querySelector("#sign-in-form");
const capture = document.querySelector("#capture");
const server = document.querySelector("#server");
const signIn = document.querySelector("#sign-in");
const code = document.querySelector("#code");
const title = document.querySelector("#title");
const notes = document.querySelector("#notes");
const url = document.querySelector("#url");
const source = document.querySelector("#source");
const hint = document.querySelector("#hint");
const status = document.querySelector("#status");

let draftSource = "";

function setStatus(message) {
  status.textContent = message ?? "";
  status.hidden = status.textContent === "";
}

function showCapture() {
  signin.hidden = true;
  capture.hidden = false;
  title.focus();
}

function showSignIn() {
  capture.hidden = true;
  signin.hidden = false;
  signInForm.hidden = false;
  code.hidden = true;
  signIn.disabled = false;
  server.disabled = false;
  server.focus();
}

function showCode(userCode) {
  signInForm.hidden = true;
  code.hidden = false;
  code.textContent = `Enter ${userCode} in the browser.`;
}

const main = document.querySelector("main");

// The window takes the panel's height. Any part that appears, disappears,
// or wraps to more lines refits it, with no fit() call after each change.
const fitter = new ResizeObserver(() => fit());
for (const el of main.children) fitter.observe(el);

function fit() {
  const style = getComputedStyle(main);
  const children = [...main.children].filter((el) => !el.hidden);
  const gap = parseFloat(style.rowGap) || 0;
  const content = children.reduce((sum, el) => sum + el.getBoundingClientRect().height, 0);
  const gaps = Math.max(0, children.length - 1) * gap;
  const pad = parseFloat(style.paddingTop) + parseFloat(style.paddingBottom);
  const border = parseFloat(style.borderTopWidth) + parseFloat(style.borderBottomWidth);
  const height = Math.ceil(content + gaps + pad + border);
  if (height < 1) return;
  getCurrentWindow()
    .setSize(new LogicalSize(PANEL_WIDTH, height))
    .catch(() => {});
}

function applyDraft(draft) {
  if (!draft) return;
  title.value = draft.title ?? "";
  notes.value = draft.notes ?? "";
  url.value = draft.url ?? "";
  draftSource = draft.source ?? "";
  source.hidden = draftSource === "";
  source.textContent = draftSource;
  if (!capture.hidden) {
    title.focus();
    title.select();
  }
}

document.querySelector("#close").addEventListener("click", () => invoke("hide"));

document.addEventListener("keydown", (event) => {
  if (event.key === "Escape") invoke("hide");
});

signIn.addEventListener("click", async () => {
  setStatus("");
  signIn.disabled = true;
  server.disabled = true;
  try {
    const started = await invoke("begin_sign_in", { server: server.value });
    showCode(started.userCode);
  } catch (error) {
    signIn.disabled = false;
    server.disabled = false;
    setStatus(String(error));
  }
});

let adding = false;

capture.addEventListener("submit", async (event) => {
  event.preventDefault();
  // Enter twice, or Enter then the button, must not push two tasks.
  if (adding) return;
  adding = true;
  const button = capture.querySelector("button[type=submit]");
  if (button) button.disabled = true;
  setStatus("");
  try {
    await invoke("add_task", {
      title: title.value,
      notes: notes.value,
      url: url.value,
      source: draftSource,
    });
    title.value = "";
    notes.value = "";
    url.value = "";
    await invoke("hide");
  } catch (error) {
    // A capture that signed the device out is answered by "signed-out".
    if (!capture.hidden) setStatus(String(error));
  } finally {
    adding = false;
    if (button) button.disabled = false;
  }
});

listen("draft", (event) => applyDraft(event.payload));

listen("signed-in", () => {
  code.hidden = true;
  setStatus("");
  showCapture();
  title.focus();
});

listen("sign-in-failed", (event) => {
  showSignIn();
  setStatus(String(event.payload));
});

// The payload says why, when the server ended the sign-in.
listen("signed-out", (event) => {
  showSignIn();
  setStatus(event.payload ?? "");
});

invoke("session").then(async (session) => {
  server.value = session.server ?? "";
  if (session.shortcutError) setStatus(session.shortcutError);
  if (session.selectionHint) {
    hint.hidden = false;
    hint.textContent = session.selectionHint;
  }
  if (session.signedIn) showCapture();
  else showSignIn();
  applyDraft(await invoke("current_draft"));
});
