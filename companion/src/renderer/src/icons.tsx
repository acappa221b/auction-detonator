/** Small line icons drawn here (no icon library, no Blizzard art). */
import type { JSX } from "react";

const PATHS: Record<string, string> = {
  dashboard: "M3 13h8V3H3zm0 8h8v-6H3zm10 0h8V11h-8zm0-18v6h8V3z",
  goblin: "M3 7a2 2 0 0 1 2-2h10.2a2 2 0 0 1 1.5.7l4.3 5a2 2 0 0 1 0 2.6l-4.3 5a2 2 0 0 1-1.5.7H5a2 2 0 0 1-2-2zM8 12h.01",
  transactions: "M4 7h13l-3-3m6 13H7l3 3",
  reports: "M5 21V10m7 11V4m7 17v-7",
  search: "M11 18a7 7 0 1 1 0-14 7 7 0 0 1 0 14zm10 3-5-5",
  lists: "M9 6h11M9 12h11M9 18h11M4 6h.01M4 12h.01M4 18h.01",
  inventory: "M4 8h16v12H4zM8 8V5h8v3M4 13h16",
  professions: "M14 4l6 6-2 2-6-6zM12 6l-9 9 3 3 9-9M3 21h7",
  auctions: "M14 4l6 6-3 3-6-6zm-3 3-8 8 3 3 8-8M3 21h10",
  disenchant: "M12 2l2.5 6.5L21 11l-6.5 2.5L12 20l-2.5-6.5L3 11l6.5-2.5z",
  alerts: "M6 16V11a6 6 0 0 1 12 0v5l2 2H4zm4 4a2 2 0 0 0 4 0",
  settings: "M12 15a3 3 0 1 0 0-6 3 3 0 0 0 0 6zm8-3 2-1-2-4-2 1-2-2V4h-4v2L8 8 6 7l-2 4 2 1v2l-2 1 2 4 2-1 2 2v2h4v-2l2-2 2 1 2-4-2-1z",
  diagnostics: "M3 12h4l3-8 4 16 3-8h4",
  theme: "M12 3a9 9 0 1 0 9 9 7 7 0 0 1-9-9z",
  admin: "M12 3 4 6v6c0 4.5 3.4 8.3 8 9 4.6-.7 8-4.5 8-9V6zm0 6a2.5 2.5 0 1 1 0 5 2.5 2.5 0 0 1 0-5zm-4 9c.8-2 2.3-3 4-3s3.2 1 4 3",
  updates: "M12 3v11m0 0-4-4m4 4 4-4M4 16v4h16v-4",
  sync: "M20 11a8 8 0 0 0-14.9-3M4 4v4h4m-4 5a8 8 0 0 0 14.9 3M20 20v-4h-4",
  heart: "M12 20s-7.5-4.6-7.5-10.2A4.3 4.3 0 0 1 12 7.2a4.3 4.3 0 0 1 7.5 2.6C19.5 15.4 12 20 12 20z",
  phone: "M8 2h8a2 2 0 0 1 2 2v16a2 2 0 0 1-2 2H8a2 2 0 0 1-2-2V4a2 2 0 0 1 2-2zm3 16h2",
};

export function Icon({ name, size = 18 }: { name: string; size?: number }): JSX.Element {
  return (
    <svg width={size} height={size} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8"
      strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
      <path d={PATHS[name] ?? PATHS.dashboard} />
    </svg>
  );
}
