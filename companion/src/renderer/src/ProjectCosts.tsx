/**
 * The Dashboard card "What Auction Detonator costs us": the servers this month (counted by Google) and
 * the team's other bills, the same numbers as the site (packages/shared/src/costs.ts). Hidden when
 * the numbers are not known (no internet, or nothing published yet).
 */
import { useEffect, useState, type JSX } from "react";
import { monthlyOf, type ProjectCosts } from "@apedo/shared";
import { localeOf } from "../../common/languages";
import { useApp } from "./context";

export function ProjectCostsCard(): JSX.Element | null {
  const { t, settings } = useApp();
  const [costs, setCosts] = useState<ProjectCosts | null>(null);

  useEffect(() => {
    let live = true;
    void window.apedo.projectCosts().then((next) => { if (live) setCosts(next); }).catch(() => undefined);
    return () => { live = false; };
  }, []);

  if (!costs || (costs.cloud === null && costs.fixed.length === 0)) return null;
  const locale = localeOf(settings?.language);
  const money = (n: number): string => {
    try {
      return new Intl.NumberFormat(locale, { style: "currency", currency: costs.currency }).format(n);
    } catch {
      return `${costs.currency} ${n.toFixed(2)}`;
    }
  };
  const [year, month] = costs.month.split("-").map(Number);
  const monthName = new Date(Date.UTC(year, month - 1, 15)).toLocaleDateString(locale, { month: "long", year: "numeric", timeZone: "UTC" });

  return (
    <div className="card section project-costs">
      <h2>{t("costs.title")}</h2>
      <p className="hint">{t("costs.text", { month: monthName })}</p>
      <table className="table">
        <tbody>
          <tr>
            <td>{t("costs.cloud")}</td>
            <td className="num">{costs.cloud === null ? t("costs.cloud.wait") : money(costs.cloud)}</td>
          </tr>
          {costs.fixed.map((item) => (
            <tr key={item.name}>
              <td>{item.name}{item.per === "year" && <span className="hint"> · {t("costs.year", { amount: money(item.amount) })}</span>}</td>
              <td className="num">{money(monthlyOf(item))}</td>
            </tr>
          ))}
          <tr className="total">
            <td><strong>{t("costs.total")}</strong></td>
            <td className="num"><strong>{money(costs.totalMonthly)}</strong></td>
          </tr>
        </tbody>
      </table>
      <div className="row wrap">
        <button className="button" onClick={() => void window.apedo.openSupportPage()}>{t("costs.help")}</button>
        {costs.cloudAt && <span className="hint">{t("costs.updated", { date: new Date(costs.cloudAt).toLocaleString(locale) })}</span>}
      </div>
    </div>
  );
}
