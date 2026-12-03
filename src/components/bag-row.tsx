"use client";

import type { CSSProperties } from "react";
import { BagIcon } from "@/components/bag-icon";
import { useMilk } from "@/components/milk-provider";
import { PLACES, SIDES, bagName, expLabel, expiry, placeShort, progress, remainText, status, whenText, type Bag } from "@/lib/milk";

export const dotStyle = (color: string) => ({ "--c": color }) as CSSProperties;

export function BagRow({ bag }: { bag: Bag }) {
  const { household, fmt, now, open } = useMilk();
  const st = status(bag, household, now);
  const pct = progress(bag, household, now);
  const e = expiry(bag, household);
  return (
    <li>
      <button className="bagrow" onClick={() => open({ type: "bag", id: bag.id })}>
        <BagIcon ml={bag.ml} place={bag.place} />
        <span className="main">
          <span className="lbl">{bagName(bag.pumpedAt)}</span>
          <span className="meta">
            <span className="dot" style={dotStyle(PLACES[bag.place].color)} />
            {placeShort(bag, household, now)}
            {bag.origMl && bag.active ? ` · ป้อนไปแล้ว ${fmt.amt(bag.origMl - bag.ml)}` : ""}
            {bag.side && ` · ${SIDES[bag.side]}`}
            {bag.note && ` · ${bag.note}`}
          </span>
          {e != null && <span className={`exp ${st}`}>{expLabel(st)} <b>{whenText(e, now)}</b></span>}
        </span>
        <span className="right">
          <span className="ml">{fmt.amt(bag.ml)}</span>
          {st !== "done" && <span className={`pill ${st}`}>{remainText(bag, household, now)}</span>}
        </span>
        {st !== "done" && (
          <span className={`prog ${st}`} aria-hidden="true"><i style={{ width: `${pct.toFixed(1)}%` }} /></span>
        )}
      </button>
    </li>
  );
}
