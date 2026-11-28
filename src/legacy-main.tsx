import React from "react";
import ReactDOM from "react-dom/client";
import "./lib/i18n";
import App from "./App";
import { AuthProvider } from "./context/AuthContext";
import { LocaleContent } from "./components/LocaleContent";
import "./index.css";
import "./organizer-mvp.css";

export function mountLegacyApp(root: ReactDOM.Root) {
  const savedTheme = window.localStorage.getItem("qpassa-theme");
  document.documentElement.dataset.theme = savedTheme === "light" ? "light" : "dark";

  root.render(
    <React.StrictMode>
      <AuthProvider>
        <LocaleContent>
          <App />
        </LocaleContent>
      </AuthProvider>
    </React.StrictMode>,
  );
}
