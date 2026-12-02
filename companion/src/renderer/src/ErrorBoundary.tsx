/**
 * A screen that breaks never leaves a blank window: this shows what happened, a way back, and the
 * error goes to the log (the main process writes the window's console errors to it).
 */
import { Component, type ErrorInfo, type JSX, type ReactNode } from "react";
import { translate } from "./i18n";
import type { Language } from "../../common/api";

interface Props {
  language: Language;
  /** Changes when the user opens another screen: the error is forgotten. */
  screen: string;
  onHome(): void;
  children: ReactNode;
}

interface State {
  error: Error | null;
  screen: string;
}

export class ErrorBoundary extends Component<Props, State> {
  override state: State = { error: null, screen: this.props.screen };

  static getDerivedStateFromError(error: Error): Partial<State> {
    return { error };
  }

  static getDerivedStateFromProps(props: Props, state: State): Partial<State> | null {
    return props.screen !== state.screen ? { error: null, screen: props.screen } : null;
  }

  override componentDidCatch(error: Error, info: ErrorInfo): void {
    console.error(`screen ${this.props.screen} failed: ${error.message}`, info.componentStack?.slice(0, 300));
  }

  override render(): ReactNode {
    if (!this.state.error) return this.props.children;
    const t = (key: Parameters<typeof translate>[1]): string => translate(this.props.language, key);
    return (
      <div className="empty" role="alert">
        <div>
          <h1 className="page-title">{t("err.title")}</h1>
          <p>{t("err.text")}</p>
          <p className="hint mono">{this.state.error.message.slice(0, 200)}</p>
          <div className="row" style={{ justifyContent: "center", marginTop: 14 }}>
            <button className="button primary" onClick={() => this.setState({ error: null })}>{t("err.retry")}</button>
            <button className="button" onClick={this.props.onHome}>{t("err.home")}</button>
          </div>
        </div>
      </div>
    ) as JSX.Element;
  }
}
