import { seenAppointmentsKey } from "@/features/auth/account-browser-data";
import type { WorkoutAppointment } from "./appointments";

function seen(owner: string): string[] {
  try {
    const ids: unknown = JSON.parse(localStorage.getItem(seenAppointmentsKey(owner)) ?? "[]");
    return Array.isArray(ids) ? ids.filter((id) => typeof id === "string") : [];
  } catch { return []; }
}

/** Whether this browser has already shown the person that the date was called off. */
export const appointmentSeen = (owner: string, id: string) => seen(owner).includes(id);

export function rememberCalledOff(owner: string, appointments: readonly WorkoutAppointment[]) {
  const ids = appointments.filter(({ status, startsAt }) => (status === "cancelled" || status === "declined") && startsAt > Date.now()).map(({ id }) => id);
  try {
    if (ids.length) localStorage.setItem(seenAppointmentsKey(owner), JSON.stringify(ids));
    else localStorage.removeItem(seenAppointmentsKey(owner));
  } catch { /* Browser storage may be unavailable. The line on the home page then stays until the date has passed. */ }
}
