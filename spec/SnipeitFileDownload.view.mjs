export const title = "Save-SnipeitApiFile origin guard, staging, and atomic commit";

export const state = (v) => {
  if (v.phase === "idle") return "Idle (destination intact)";
  if (v.phase === "validated") {
    return v.mode === "explicitApiKey"
      ? "Validated (-ApiKey mode)"
      : "Validated (session mode)";
  }
  if (v.phase === "staged") return "Binary staged in .tmp_*";
  if (v.phase === "done") return "Committed atomically";
  if (v.phase === "aborted") {
    return v.wireSent.origin === "NONE"
      ? "Blocked pre-transfer (origin/no-clobber)"
      : "Aborted post-transfer (302/error envelope)";
  }
  return v.phase;
};

export const group = (v) => {
  if (v.phase === "idle") return "Idle";
  if (v.phase === "done") return "Committed";
  if (v.phase === "aborted") return "Guarded";
  return "In flight";
};

export const colors = {
  Idle: "blue",
  "In flight": "teal",
  Committed: "purple",
  Guarded: "yellow",
};

export const step = (action, from, to) => {
  switch (action) {
    case "SwitchGlobalSession":
      return "global session switches tenant";
    case "StartDownload":
      return to.phase === "aborted"
        ? "guard blocks mismatched origin/basePath or no-clobber"
        : "origin, basePath, and -Force validated";
    case "TransferAndStage":
      return to.phase === "staged"
        ? "HTTPS binary streamed to .tmp_*"
        : "302 redirect, HTTP 200 error, or network fault cleans .tmp_*";
    case "AtomicCommit":
      return "File.Replace commits atomically and removes .tmp_*";
    case "DownloadReset":
      return "download completes and returns to idle";
    default:
      return action;
  }
};
