export type ClassRow = { id: string; form_level: string; class_name: string | null };

/** Sorted class options; a class row without a class name stands for the whole form. */
export function classOptions(rows: ClassRow[]) {
  return [...rows]
    .sort((a, b) => a.form_level.localeCompare(b.form_level, undefined, { numeric: true }) || (a.class_name || "").localeCompare(b.class_name || ""))
    .map((row) => ({ id: row.id, form: row.form_level, label: row.class_name ? `${row.form_level} ${row.class_name}` : `${row.form_level} (whole form)` }));
}
