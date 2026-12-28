import { act, fireEvent, render, screen } from "@testing-library/react";
import { createRoot } from "react-dom/client";
import { afterEach, expect, it, vi } from "vitest";

import { App } from "./App";
import { AppBoundary } from "./AppBoundary";
import * as ui from "./components/ui";
import * as signInPage from "./pages/SignInPage";

afterEach(() => {
  window.history.replaceState(null, "", "/");
  vi.restoreAllMocks();
  vi.unstubAllGlobals();
});

const retry = () => fireEvent.click(screen.getByRole("button", { name: "Try again" }));

it("tries a persistent render failure once per click and keeps the exception off the page", () => {
  function Broken(): never {
    throw new Error("private details");
  }
  const caught = vi.fn();
  render(<AppBoundary><Broken /></AppBoundary>, { onCaughtError: caught });
  expect(caught).toHaveBeenCalledTimes(1);
  expect(screen.getByRole("alert").textContent).toContain("couldn't display");
  retry();
  expect(caught).toHaveBeenCalledTimes(2);
  expect(screen.getByRole("alert")).toBeTruthy();
  expect(document.body.textContent).not.toContain("private details");
});

it("mounts the recovery screen through the real entry point", async () => {
  const host = document.createElement("div");
  host.id = "root";
  document.body.append(host);
  const root = createRoot(host, { onCaughtError: vi.fn() });
  // Keep the root so the test can unmount the application after main.tsx runs.
  vi.doMock("react-dom/client", () => ({ createRoot: () => root }));
  vi.stubGlobal("BroadcastChannel", undefined);
  vi.stubGlobal("fetch", () => Promise.resolve(Response.json({}, { status: 401 })));
  try {
    await act(async () => { await import("./main"); });
    expect(host.contains(screen.getByRole("alert"))).toBe(true);
    expect(screen.getByRole("button", { name: "Try again" })).toBeTruthy();
  } finally {
    vi.doUnmock("react-dom/client");
    act(() => root.unmount());
    host.remove();
  }
});

it.each(["missing", "blocked"])("recovers after the browser channel was %s", async (reason) => {
  const channel = globalThis.BroadcastChannel;
  vi.stubGlobal("BroadcastChannel", reason === "missing" ? undefined : class {
    constructor() {
      throw new DOMException("private details", "SecurityError");
    }
  });
  const calls = vi.fn<typeof fetch>(() => Promise.resolve(Response.json({ error: "authentication required" }, { status: 401 })));
  vi.stubGlobal("fetch", calls);
  render(<AppBoundary><App /></AppBoundary>, { onCaughtError: vi.fn() });
  expect(await screen.findByRole("alert")).toBeTruthy();
  expect(document.body.textContent).not.toContain("private details");
  vi.stubGlobal("BroadcastChannel", channel);
  retry();
  expect(await screen.findByRole("heading", { name: "Sign in" })).toBeTruthy();
  expect(screen.queryByRole("alert")).toBeNull();
  expect(calls.mock.calls.map(([path, init]) => [init?.method ?? "GET", path])).toEqual([
    ["GET", "/api/session"], ["GET", "/api/session"],
  ]);
});

it("leaves an ordinary 503 to the session page", async () => {
  vi.stubGlobal("fetch", () => Promise.resolve(Response.json({ error: "service temporarily unavailable" }, { status: 503 })));
  render(<AppBoundary><App /></AppBoundary>);
  expect((await screen.findByRole("alert")).textContent).toBe("service temporarily unavailable");
  expect(screen.getByRole("button", { name: "Sign out" })).toBeTruthy();
});

const fixtures = import.meta.glob("./api/fixtures/{scan_plain_legit,version}.json", { import: "default", eager: true });
const anna = { id: "1", login: "anna", organisation: "demo", role: "admin" };
const nextUser = { id: "2", login: "ben", organisation: "other", role: "employee" };

function start(next: typeof anna | null, write: (init: RequestInit) => Response | Promise<Response>) {
  let sessions = 0;
  const writes: string[] = [];
  vi.stubGlobal("fetch", vi.fn<typeof fetch>(async (path, init) => {
    if (typeof path !== "string") throw new Error("Expected an API path");
    if (init?.method && init.method !== "GET") {
      writes.push(`${init.method} ${path}`);
      return write(init);
    }
    if (path === "/api/session") {
      const user = ++sessions === 1 ? anna : next;
      return user ? Response.json({ user }) : Response.json({ error: "authentication required" }, { status: 401 });
    }
    if (path === "/api/users") {
      const users = writes.length ? [{ ...nextUser, disabled: false, must_change_password: true }] : [];
      return Response.json({ users, truncated: false });
    }
    if (path === "/api/version") return Response.json(fixtures["./api/fixtures/version.json"]);
    throw new Error(`Unexpected read: ${path}`);
  }));
  render(<AppBoundary><App /></AppBoundary>, { onCaughtError: vi.fn() });
  return (request: string) => {
    expect(sessions).toBe(2);
    expect(writes).toEqual([request]);
  };
}

function failRender(): never {
  throw new Error("private details");
}

async function recoveryScreen() {
  await screen.findByRole("button", { name: "Try again" });
  expect(screen.getByRole("alert").textContent).toContain("couldn't display");
  expect(document.body.textContent).not.toMatch(/private details|private draft|anna@demo|temporary-secret|private.eml/);
}

it.each(["active", "expired", "different"])("does not resend a scan after a render failure (%s session)", async (session) => {
  const user = session === "expired" ? null : session === "active" ? anna : nextUser;
  const check = start(user, () => Response.json(fixtures["./api/fixtures/scan_plain_legit.json"]));
  const score = vi.spyOn(ui, "ScoreBar").mockImplementation(failRender);
  fireEvent.change(await screen.findByLabelText(/Raw email/), { target: { value: "private draft" } });
  fireEvent.click(screen.getByRole("button", { name: "Scan" }));
  await recoveryScreen();
  expect(score).toHaveBeenCalled();
  score.mockRestore();
  retry();
  if (user) {
    expect((await screen.findByLabelText<HTMLTextAreaElement>(/Raw email/)).value).toBe("");
    expect(screen.getByText(`${user.login}@${user.organisation}`)).toBeTruthy();
    expect(screen.queryByText("Result")).toBeNull();
    if (user === nextUser) {
      expect(screen.queryByText("anna@demo")).toBeNull();
      expect(screen.queryByRole("link", { name: "Accounts" })).toBeNull();
    }
  } else {
    await screen.findByRole("heading", { name: "Sign in" });
  }
  check("POST /api/scan");
});

it("does not repeat a password change if the sign-in page fails to render", async () => {
  const check = start(null, () => Response.json({ status: "password changed" }));
  const signIn = vi.spyOn(signInPage, "SignInPage").mockImplementation(failRender);
  fireEvent.click(await screen.findByRole("link", { name: "Change password" }));
  for (const label of ["Current password", "New password", "The same password again"]) {
    fireEvent.change(await screen.findByLabelText(label), {
      target: { value: label === "Current password" ? "old test password" : "new test password" },
    });
  }
  fireEvent.click(screen.getByRole("button", { name: "Change password" }));
  await recoveryScreen();
  expect(signIn).toHaveBeenCalled();
  signIn.mockRestore();
  retry();
  expect((await screen.findByLabelText<HTMLInputElement>("Password")).value).toBe("");
  check("PUT /api/session/password");
});

it("reloads the account list without recreating the user or displaying the temporary password", async () => {
  const check = start(anna, () => Response.json({ temporary_password: "temporary-secret" }, { status: 201 }));
  const copy = vi.spyOn(ui, "CopyButton").mockImplementation(failRender);
  fireEvent.click(await screen.findByRole("link", { name: "Accounts" }));
  fireEvent.change(await screen.findByLabelText("Login"), { target: { value: "ben" } });
  fireEvent.click(screen.getByRole("button", { name: "Add" }));
  await recoveryScreen();
  expect(copy).toHaveBeenCalled();
  copy.mockRestore();
  retry();
  await screen.findByText("ben@demo");
  expect(document.body.textContent).not.toContain("temporary-secret");
  check("POST /api/users");
});

it("ignores a late upload response and never resends the file", async () => {
  let finish!: (response: Response) => void;
  const pending = new Promise<Response>((resolve) => { finish = resolve; });
  let sent: BodyInit | null | undefined;
  const check = start(anna, ({ body }) => {
    sent = body;
    return pending;
  });
  const button = ui.Button;
  const submit = vi.spyOn(ui, "Button").mockImplementation((props) => {
    if (props.children === "Scan" && props.disabled) failRender();
    return button(props);
  });
  fireEvent.click(await screen.findByRole("button", { name: "Upload" }));
  const file = new File(["private draft"], "private.eml", { type: "message/rfc822" });
  fireEvent.change(screen.getByLabelText("Choose an email file"), { target: { files: [file] } });
  fireEvent.click(screen.getByRole("button", { name: "Scan" }));
  await recoveryScreen();
  expect(((sent as FormData).get("email") as File).name).toBe(file.name);
  submit.mockRestore();
  retry();
  await screen.findByLabelText(/Raw email/);
  await act(async () => {
    finish(Response.json(fixtures["./api/fixtures/scan_plain_legit.json"]));
    await pending;
  });
  fireEvent.click(screen.getByRole("button", { name: "Upload" }));
  expect(screen.queryByText(file.name)).toBeNull();
  expect(screen.queryByText("Result")).toBeNull();
  check("POST /api/scan");
});
