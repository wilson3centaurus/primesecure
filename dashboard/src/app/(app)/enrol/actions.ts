"use server";

import { revalidatePath } from "next/cache";
import { canManage, getCurrentSchool, requireStaff } from "@/lib/auth";
import { createClient } from "@/lib/supabase/server";
import { parseEnrolment } from "@/lib/enrolment";

export type EnrolState = { error?: string; enrolled?: string } | undefined;

export async function enrolPrimeBook(_: EnrolState, form: FormData): Promise<EnrolState> {
  const staff = await requireStaff();
  const school = await getCurrentSchool();
  if (!school || !canManage(staff, school.id)) return { error: "Only school administrators can enrol PrimeBooks." };
  const { code, primeId } = parseEnrolment(String(form.get("enrolment") ?? ""));
  if (!code && !primeId) return { error: "Scan the QR code on the PrimeBook, or type the six-digit code it shows." };
  const name = String(form.get("student_name") ?? "").trim();
  const classForm = Number(form.get("class_form"));
  const section = String(form.get("class_section") ?? "").trim().toUpperCase();
  if (name.length < 2) return { error: "Enter the student's full name." };
  if (!Number.isInteger(classForm) || classForm < 1 || classForm > 6 || !/^[A-Z]{1,4}$/.test(section)) {
    return { error: "Choose a form from 1 to 6 and a class letter." };
  }
  const supabase = await createClient();
  const { error } = await supabase.schema("primesecure").rpc("staff_enrol_device", {
    p_school: school.id, p_student_name: name, p_class_form: classForm, p_class_section: section,
    p_code: code, p_prime_id: code ? null : primeId,
  });
  if (error) return { error: error.message };
  revalidatePath("/devices");
  return { enrolled: name };
}

export type ConvertState = { error?: string; converted?: string } | undefined;

/** RoboKorda only: turns a Private PrimeBook into a Student PrimeBook of the selected school. */
export async function convertPrivatePrimeBook(_: ConvertState, form: FormData): Promise<ConvertState> {
  const staff = await requireStaff();
  if (staff.role !== "super_admin") return { error: "Only RoboKorda can convert a Private PrimeBook." };
  const school = String(form.get("school_id") ?? "");
  if (!school) return { error: "Choose the school first." };
  const device = String(form.get("device_id") ?? "");
  const name = String(form.get("student_name") ?? "").trim();
  const classForm = Number(form.get("class_form"));
  const section = String(form.get("class_section") ?? "").trim().toUpperCase();
  const supabase = await createClient();
  const { error } = await supabase.schema("primesecure").rpc("staff_convert_private_device", {
    p_device: device, p_school: school, p_student_name: name, p_class_form: classForm, p_class_section: section,
  });
  if (error) return { error: error.message };
  revalidatePath(`/devices/${device}`);
  return { converted: name };
}
