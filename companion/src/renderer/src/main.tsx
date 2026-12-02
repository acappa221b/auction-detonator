import { StrictMode, type JSX } from "react";
import { createRoot } from "react-dom/client";
import { App } from "./App";
import { AppProvider, useApp } from "./context";
import { Gate } from "./Gate";
import { Onboarding } from "./Onboarding";
import "./theme.css";

/** Nothing opens without a Google account and a license (or in the 100% local mode): the door first, the welcome steps once, then the app. */
function Root(): JSX.Element {
  const { license, settings } = useApp();
  if (!license || !settings) return <div className="gate" />;
  if (!license.allowed) return <Gate />;
  return settings.onboardingDone ? <App /> : <Onboarding />;
}

createRoot(document.getElementById("root")!).render(
  <StrictMode>
    <AppProvider>
      <Root />
    </AppProvider>
  </StrictMode>,
);
