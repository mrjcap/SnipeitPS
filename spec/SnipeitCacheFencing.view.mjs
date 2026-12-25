export const title = "SnipeitCache concurrent generation fencing";

export const state = (v) => {
  const p1 = v.wPhase[1];
  const p2 = v.wPhase[2];
  const inFlight = [p1, p2].filter((p) => p === "pinned" || p === "fetched").length;
  const cached = (v.store.T1.src !== "NONE" ? 1 : 0) + (v.store.T2.src !== "NONE" ? 1 : 0);
  const fenced = v.gen > 0 ? " (fenced)" : "";
  if (inFlight === 2) return `Two fetches in flight${fenced}`;
  if (inFlight === 1) return `One fetch in flight${fenced}`;
  if (cached > 0) return `Cache populated${fenced}`;
  return `Cache empty${fenced}`;
};

export const group = (v) => {
  if (v.gen > 0) return "Fenced";
  if (v.store.T1.src !== "NONE" || v.store.T2.src !== "NONE") return "Cached";
  return "Cold";
};

export const colors = {
  Cold: "blue",
  Cached: "teal",
  Fenced: "purple",
};

export const step = (action, from, to) => {
  switch (action) {
    case "ServerMutate":
      return "server inventory updates to v2";
    case "ConnectSwitchAndClear":
      return "Connect-SnipeitPS switches tenant and clears cache";
    case "ClearCache":
      return "Clear-SnipeitCache bumps generation";
    case "RemoveKey":
      return "cache removes key and bumps generation";
    case "WorkerStart":
      return "completer misses cache and pins tenant";
    case "WorkerFetch":
      return "unlocked HTTP fetch returns";
    case "WorkerCommit":
      return "Lock 2 commits or discards via generation fence";
    case "WorkerReset":
      return "completer returns results";
    default:
      return action;
  }
};
