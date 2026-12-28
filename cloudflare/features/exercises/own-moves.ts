import { createContext } from "react";
import type { ExerciseProfile } from "@/features/library/model";

/** The person's saved moves and the names they planned or logged, for every place that offers the exercise library. */
export const OwnMoves = createContext<{ profiles: ExerciseProfile[]; names: string[] }>({ profiles: [], names: [] });
