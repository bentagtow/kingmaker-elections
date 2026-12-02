// Snake order, matching the server's team_on_clock: odd rounds go 1..n, even rounds n..1.
export function slotForPick(pick: number, teamCount: number) {
  const round = Math.floor((pick - 1) / teamCount) + 1;
  const index = (pick - 1) % teamCount;
  return round % 2 === 1 ? index + 1 : teamCount - index;
}

export function roundForPick(pick: number, teamCount: number) {
  return Math.floor((pick - 1) / teamCount) + 1;
}
