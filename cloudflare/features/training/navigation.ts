"use client";

import { useCallback, useEffect, useRef, useState } from "react";
import { workoutAt } from "./route";

const prefix = "/training/";
export function useTrainingNavigation(initialId: string | null = null) {
  const [id, setId] = useState(initialId);
  const entered = useRef(new Set<string>());
  useEffect(() => {
    const readPath = () => setId(workoutAt(window.location.pathname));
    window.addEventListener("popstate", readPath);
    return () => window.removeEventListener("popstate", readPath);
  }, []);

  const enter = useCallback((workout: string) => {
    if (workoutAt(window.location.pathname) === workout) return;
    window.history.pushState({ spotterWorkout: workout }, "", prefix + workout);
    entered.current.add(workout);
    setId(workout);
  }, []);

  const leave = useCallback(() => {
    const state = window.history.state;
    // After a reload, the entry before this one belongs to the old page. Going back would load it again and lose what is open.
    if (state?.spotterWorkout && entered.current.has(state.spotterWorkout) && state.spotterWorkout === workoutAt(window.location.pathname)) {
      window.history.back();
    } else {
      window.history.replaceState(null, "", "/");
      setId(null);
    }
  }, []);

  return { id, enter, leave };
}
