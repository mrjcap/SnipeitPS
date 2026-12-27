export const title = "SnipeitPS session isolation (Origins x Keys, safety + liveness)";

export const state = (v) => {
  if (v.opPhase === "idle") {
    if (v.legOrigin !== "NONE" && v.legKey === "NONE" && v.legOrigin !== v.sessOrigin) {
      return "Idle (cross-origin URL-only override)";
    }
    return v.legOrigin !== "NONE" ? "Idle (legacy override active)" : "Idle";
  }
  if (v.opPhase === "pinned") {
    if (v.opOrigin !== v.pinOrigin || v.opIntentKey !== v.pinKey) {
      return "Pinned mismatched tenant";
    }
    if (v.opKind === "single") return "Single call pinned";
    if (v.opKind === "paginate") return "Paginated call pinned";
    return "Pre-pinned cmdlet ready";
  }
  if (v.opPhase === "step1") return "Step/page 1 sent";
  if (v.opPhase === "done") return "Completed cleanly";
  if (v.opPhase === "aborted") return "Blocked by endpoint guard";
  return v.opPhase;
};

export const group = (v) => {
  if (v.opPhase === "pinned" && (v.opOrigin !== v.pinOrigin || v.opIntentKey !== v.pinKey)) {
    return "Broken";
  }
  if (v.opPhase === "idle") return "Session";
  if (v.opPhase === "done") return "Done";
  if (v.opPhase === "aborted") return "Guarded";
  return "In flight";
};

export const colors = {
  Session: "blue",
  "In flight": "teal",
  Done: "purple",
  Guarded: "yellow",
  Broken: "orange",
};

export const step = (action, from, to) => {
  switch (action) {
    case "ConnectSwitch":
      return "Connect-SnipeitPS switches tenant";
    case "EnterLegacyBoth":
      return "legacy override sets URL and key";
    case "EnterLegacyUrlOnly":
      return "legacy URL-only override activates";
    case "ExitLegacy":
      return "legacy override exits";
    case "SingleStart":
      return to.opPhase === "aborted"
        ? "call rejected by cross-origin URL-only guard"
        : "single call pins session and URI (1 lock)";
    case "SingleDispatch":
      return "single request sent on pinned tenant";
    case "PaginateStart":
      return to.opPhase === "aborted"
        ? "call rejected by cross-origin URL-only guard"
        : "paginated call pins session and URI (1 lock)";
    case "PaginateDispatchPage1":
      return "page 1 sent on pinned tenant";
    case "PaginateDispatchPage2":
      return "page 2 sent on pinned tenant";
    case "PrePinnedStart":
      return to.opPhase === "aborted"
        ? "call rejected by cross-origin URL-only guard"
        : "pre-pinned cmdlet snapshots session (1 lock)";
    case "PrePinnedStep1":
      return "pre-pinned step 1 sent";
    case "PrePinnedStep2":
      return "pre-pinned step 2 sent";
    case "OpReset":
      return "operation completes and returns to idle";
    default:
      return action;
  }
};
