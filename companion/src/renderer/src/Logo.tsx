/**
 * The Auction Detonator logo: the orange torpedo (same shape as packages/shared/assets/torpedo.svg).
 * Decorative: the name is always written next to it, so it is hidden from screen readers.
 */
import type { JSX } from "react";

export function TorpedoMark({ size = 20 }: { size?: number }): JSX.Element {
  return (
    <svg
      width={size}
      height={(size * 14) / 22}
      viewBox="2 6 22 14"
      aria-hidden="true"
      focusable="false"
    >
      <path d="M3 13c0-3 4-6 11-6h4l5 6-5 6h-4C7 19 3 16 3 13z" fill="#ff9a1f" />
      <circle cx="9" cy="13" r="1.8" fill="#1a1206" />
    </svg>
  );
}

/** The app's name as a wordmark: "Auction" in the text color, "Detonator" in the torpedo's orange. */
export function Wordmark(): JSX.Element {
  return (
    <span className="wordmark">
      Auction <span className="wordmark-accent">Detonator</span>
    </span>
  );
}
