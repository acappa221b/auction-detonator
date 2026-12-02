import type { JSX } from "react";
import { useApp } from "../context";
import { Icon } from "../icons";
import type { ModuleDef } from "../modules";

/** A screen that a later phase builds: what it will do, and when. */
export function Placeholder({ module }: { module: ModuleDef }): JSX.Element {
  const { t } = useApp();
  return (
    <>
      <h1 className="page-title">{t(module.label)}</h1>
      <p className="page-subtitle">{t("phase.coming", { phase: module.phase })}</p>
      <div className="empty">
        <div>
          <div className="empty-icon" style={{ margin: "0 auto 14px" }}>
            <Icon name={module.id} size={26} />
          </div>
          <h2>{t(module.label)}</h2>
          {module.description && <p>{t(module.description)}</p>}
        </div>
      </div>
    </>
  );
}
