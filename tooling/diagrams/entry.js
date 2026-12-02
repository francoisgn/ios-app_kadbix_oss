// SPDX-License-Identifier: MPL-2.0
import { exportToSvg } from "@excalidraw/excalidraw";
window.kadbixExport = async (scene) => {
  const svg = await exportToSvg({
    elements: scene.elements,
    appState: { ...(scene.appState || {}), exportBackground: true, viewBackgroundColor: "#ffffff", exportWithDarkMode: false, exportEmbedScene: false },
    files: scene.files || {},
  });
  return svg.outerHTML;
};
window.kadbixReady = true;
