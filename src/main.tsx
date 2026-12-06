import ReactDOM from "react-dom/client";

const internalPlatformPath = /^\/(dashboard|admin-dashboard|organizer-setup|organizer)(\/|$)/.test(window.location.pathname);

const root = ReactDOM.createRoot(document.getElementById("root")!);

if (internalPlatformPath) {
  void import("./legacy-main").then(({ mountLegacyApp }) => mountLegacyApp(root));
} else {
  void import("./attendee-main").then(({ mountAttendeeApp }) => mountAttendeeApp(root));
}
