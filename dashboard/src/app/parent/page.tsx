import type { Metadata } from "next";
import { ParentInvite } from "./invite";

export const metadata: Metadata = {
  title: "PrimeParent",
  description: "Follow your child's PrimeBook from your phone.",
  robots: { index: false, follow: false },
};

/** Public page behind the WhatsApp invite link (/parent#CODE). No school data is served here. */
export default function ParentInvitePage() {
  return <main className="mx-auto flex min-h-screen max-w-md flex-col justify-center gap-6 p-6"><ParentInvite /></main>;
}
