import { Route, Routes } from "react-router-dom";
import Layout from "./components/Layout";
import CommandCentre from "./pages/CommandCentre";
import KyaHai from "./pages/KyaHai";
import KarnaHai from "./pages/KarnaHai";
import KaunKarega from "./pages/KaunKarega";
import Kab from "./pages/Kab";
import Universe from "./pages/Universe";
import Journeys from "./pages/Journeys";
import Readiness from "./pages/Readiness";
import BuildWorld from "./pages/BuildWorld";

export default function App() {
  return (
    <Routes>
      <Route element={<Layout />}>
        <Route index element={<CommandCentre />} />
        <Route path="kya-hai" element={<KyaHai />} />
        <Route path="karna-hai" element={<KarnaHai />} />
        <Route path="kaun-karega" element={<KaunKarega />} />
        <Route path="kab" element={<Kab />} />
        <Route path="universe" element={<Universe />} />
        <Route path="journeys" element={<Journeys />} />
        <Route path="readiness" element={<Readiness />} />
        <Route path="build" element={<BuildWorld />} />
        <Route path="*" element={<CommandCentre />} />
      </Route>
    </Routes>
  );
}
