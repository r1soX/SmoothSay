import "@fontsource/inter/400.css";
import "@fontsource/inter/500.css";
import "@fontsource/inter/600.css";
import "@fontsource/inter/700.css";

import React from "react";
import ReactDOM from "react-dom/client";
import { App } from "./App";
import { FloatingHUD } from "./views/FloatingHUD";
import "./styles/theme.css";

const params = new URLSearchParams(window.location.search);
const isHud = params.get("window") === "hud";

if (isHud) {
  document.documentElement.classList.add("hud-window");
}

ReactDOM.createRoot(document.getElementById("root")!).render(
  <React.StrictMode>{isHud ? <FloatingHUD /> : <App />}</React.StrictMode>
);
