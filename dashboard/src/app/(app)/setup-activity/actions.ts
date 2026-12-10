"use server";

import { revalidatePath } from "next/cache";
import { canManage, getCurrentSchool, requireStaff } from "@/lib/auth";
import { createClient } from "@/lib/supabase/server";

const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export async function setSetupEventStatus(form:FormData) {
  const [staff,school]=await Promise.all([requireStaff(),getCurrentSchool()]);
  if(!school||!canManage(staff,school.id))return;
  const id=String(form.get("event_id")||""),status=String(form.get("status")||"");
  if(!uuid.test(id)||!["acknowledged","resolved"].includes(status))return;
  const db=await createClient();
  await db.schema("primesecure").rpc("staff_setup_event_status",{p_event:id,p_status:status});
  revalidatePath("/setup-activity");
}
