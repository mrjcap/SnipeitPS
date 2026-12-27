export const title = "SnipeitWebSessionPool scope isolation and finally-block cleanup";

export const state = (v) => {
  if (v.reqPhase === "idle") return "Idle (all pooled sessions clean)";
  if (v.reqPhase === "checked_out") return "Checked out (headers cleared)";
  if (v.reqPhase === "in_flight") return "HTTP request in flight";
  if (v.reqPhase === "response_ok") return "HTTP success (pending finally clear)";
  if (v.reqPhase === "response_err") return "HTTP error (pending finally clear)";
  return v.reqPhase;
};

export const group = (v) => {
  if (v.reqPhase === "idle") return "Idle";
  if (v.reqPhase === "response_err") return "Error";
  return "Active";
};

export const colors = {
  Idle: "blue",
  Active: "teal",
  Error: "yellow",
};

export const step = (action, from, to) => {
  switch (action) {
    case "Checkout":
      return "checkout scoped WebSession (evict on cap, Headers.Clear)";
    case "Dispatch":
      return "dispatch HTTP request with clean cookies & headers";
    case "ReceiveOutcome":
      return to.reqPhase === "response_err"
        ? "HTTP error may attach Set-Cookie / dirty headers"
        : "HTTP response may attach Set-Cookie / headers";
    case "FinallyClear":
      return "Clear-SnipeitWebSessionState expires cookies & clears headers";
    default:
      return action;
  }
};
