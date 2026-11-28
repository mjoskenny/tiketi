import React from "react";
import ReactDOM from "react-dom/client";
import AttendeePlatform from "../attendee-platform/src/app/App";
import "../attendee-platform/src/index.css";
import { AuthProvider } from "./context/AuthContext";
import { AttendeeDataProvider } from "../attendee-platform/src/app/data";

export function mountAttendeeApp(root: ReactDOM.Root) {
  root.render(
    <React.StrictMode>
      <AuthProvider>
        <AttendeeDataProvider>
          <AttendeePlatform />
        </AttendeeDataProvider>
      </AuthProvider>
    </React.StrictMode>,
  );
}
