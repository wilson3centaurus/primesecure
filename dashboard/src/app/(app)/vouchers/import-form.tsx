"use client";

import { useActionState } from "react";
import { importVouchers, type ImportState } from "./actions";

export function VoucherImportForm() {
  const [state, action, pending] = useActionState<ImportState, FormData>(importVouchers, undefined);
  return <form action={action} className="space-y-3">
    <div>
      <label className="label" htmlFor="ssid">Hotspot Wi-Fi name</label>
      <input id="ssid" name="ssid" className="input" defaultValue="Rusko-Hotspot" required maxLength={32} />
    </div>
    <div>
      <label className="label" htmlFor="codes">Voucher codes</label>
      <textarea id="codes" name="codes" className="input min-h-36 font-mono" required
        placeholder={"Paste from the UniFi voucher list or export, one per line:\n12345-67890\n23456-78901"} />
    </div>
    <button className="btn-primary" disabled={pending}>{pending ? "Importing…" : "Import vouchers"}</button>
    {state?.error ? <p className="text-sm text-red-700" role="alert">{state.error}</p> : null}
    {state?.result ? <p className="text-sm text-emerald-700" role="status">
      Imported {state.result.imported}. {state.result.duplicates ? `${state.result.duplicates} already imported. ` : ""}
      {state.result.rejected ? `${state.result.rejected} not recognised as voucher codes.` : ""}</p> : null}
  </form>;
}
