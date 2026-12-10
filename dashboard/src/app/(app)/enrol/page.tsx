import { PageHeader } from "@/components/page-header";
import { canManage, getCurrentSchool, requireStaff } from "@/lib/auth";
import { EnrolForm } from "./enrol-form";

export const metadata = { title: "Enrol a PrimeBook" };

export default async function EnrolPage() {
  const [staff, school] = await Promise.all([requireStaff(), getCurrentSchool()]);
  const allowed = !!school && canManage(staff, school.id);
  return <>
    <PageHeader title="Enrol a PrimeBook" description="Give an unassigned PrimeBook to a student in your school." />
    <section className="card mx-auto max-w-xl p-5 sm:p-7">
      {allowed ? <>
        <ol className="mb-5 list-decimal space-y-2 pl-5 text-sm leading-6 text-muted">
          <li>Turn on the PrimeBook. It shows <b>This PrimeBook is waiting for its student</b>.</li>
          <li>Scan its QR code, or type the six-digit code under it.</li>
          <li>Enter the student&apos;s name and class. The PrimeBook unlocks at its next check-in.</li>
        </ol>
        <EnrolForm />
      </> : <p className="text-sm text-red-700">Only a school administrator can enrol PrimeBooks.</p>}
    </section>
  </>;
}
