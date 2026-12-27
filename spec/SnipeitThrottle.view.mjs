export const title = "Wait-SnipeitSessionThrottle Burst/Constant/Adaptive reservation";

export const state = (v) => {
  const vals = Object.values(v.wState);
  const done = vals.filter((x) => x === "done").length;
  const sleeping = vals.filter((x) => x === "sleeping").length;
  if (done === 0 && sleeping === 0) return "Idle (window clear)";
  if (done === vals.length) return "All callers dispatched";
  if (sleeping > 0) return `Throttled (${sleeping} sleeping, ${done} done)`;
  return `Active (${done} dispatched)`;
};

export const group = (v) => {
  const vals = Object.values(v.wState);
  if (vals.every((x) => x === "idle")) return "Idle";
  if (vals.every((x) => x === "done")) return "Completed";
  if (vals.some((x) => x === "sleeping")) return "Throttled";
  return "Active";
};

export const colors = {
  Idle: "blue",
  Active: "teal",
  Throttled: "yellow",
  Completed: "purple",
};

export const step = (action) => {
  switch (action) {
    case "Reserve":
      return "atomic lock reserves slot & releases before sleep";
    case "TickClock":
      return "time advances";
    case "WakeAndDispatch":
      return "sleeping caller wakes at reserved tick";
    case "ResetCycle":
      return "window resets cleanly to idle";
    default:
      return action;
  }
};
