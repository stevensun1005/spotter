"use client";

import { lateModule } from "@/shared/late-view";

const library = lateModule(() => import("./motion-data"));

/** The drawn motions. They are large and only custom exercises and failed films need them, so they arrive after the page. */
export const useMotionLibrary = () => library.useLate().value;
