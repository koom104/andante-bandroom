"use client";

import { useEffect, useRef, useState } from "react";
import { supabase } from "./supabase";

const termsVersion = "2027-renewal-v2";
const cutoff = Date.parse("2027-02-26T00:00:00+09:00");

export function MembershipRenewal({ userId, showButton = false }: { userId: string; showButton?: boolean }) {
  const [record, setRecord] = useState<{ accepted_at: string | null; accepted_v2_at: string | null } | null>(null);
  const [open, setOpen] = useState(false);
  const [checked, setChecked] = useState(false);
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState("");
  const dialog = useRef<HTMLDialogElement>(null);
  const expired = Date.now() >= cutoff;

  useEffect(() => {
    let active = true;
    void supabase.from("membership_renewal_2027").select("accepted_at,accepted_v2_at").eq("user_id", userId).maybeSingle()
      .then(({ data, error }) => {
        if (!active || error || !data) return;
        setRecord(data);
        setOpen(!data.accepted_v2_at && Date.now() < cutoff);
      });
    return () => { active = false; };
  }, [userId]);

  useEffect(() => {
    const element = dialog.current;
    if (open && element && !element.open) element.showModal();
  }, [open]);

  function close() {
    dialog.current?.close();
    setOpen(false);
    setChecked(false);
    setError("");
  }

  async function accept() {
    if (!checked || saving || Date.now() >= cutoff) return;
    setSaving(true);
    setError("");
    try {
      const { data, error } = await supabase.rpc("accept_membership_renewal_2027", { p_terms_version: termsVersion });
      if (error || typeof data !== "string") throw error ?? new Error();
      setRecord((current) => current && { ...current, accepted_v2_at: data });
    } catch {
      setError(Date.now() >= cutoff ? "동의 기간이 종료됐습니다." : "동의를 저장하지 못했습니다. 다시 시도해 주세요.");
    } finally {
      setSaving(false);
    }
  }

  if (!record) return null;
  const accepted = Boolean(record.accepted_v2_at);
  return <>
    {showButton && <button type="button" onClick={() => setOpen(true)}
      className="mb-3 rounded-lg border border-[#f0ded7] bg-white px-3 py-2 text-sm font-semibold text-slate-800">
      {accepted ? "2027년 활동 연장 동의 완료" : "2027년 활동 연장"}
    </button>}
    {open && <dialog ref={dialog} aria-labelledby="renewal-title" onClose={close}
      onCancel={(event) => { if (saving) event.preventDefault(); }}
      className="m-auto max-h-[85dvh] w-[calc(100%-2rem)] max-w-md overflow-auto rounded-lg border border-[#f0ded7] bg-white p-5 text-slate-900 backdrop:bg-black/50 [[data-theme=dark]_&]:border-neutral-700 [[data-theme=dark]_&]:bg-neutral-900 [[data-theme=dark]_&]:text-neutral-100">
      <h2 id="renewal-title" className="text-lg font-semibold">2027년에도 안단테에서 활동하실 건가요?</h2>
      {!accepted && <p className="mt-2 text-sm leading-relaxed">
        {record.accepted_at
          ? "2027년 2월 25일까지(한국시간) 개정 안내에 동의하지 않으면 이전에 동의한 보유 기간이 그대로 적용됩니다."
          : "2027년 2월 25일까지(한국시간) 동의하면 기존 정보를 유지합니다. 기간 내 동의하지 않으면 2월 26일부터 계정과 관련 개인정보를 파기합니다."}
      </p>}
      <section aria-label="개정 개인정보 수집·이용 안내" className="my-4 border-y border-current/15 py-3 text-sm leading-relaxed">
        <h3 className="mb-2 font-semibold">개정 개인정보 수집·이용 안내</h3>
        <dl className="space-y-2">
          <div><dt className="font-semibold">이용 목적</dt><dd>2027년 회원 관리, 팀 구성, 시간표·합주 예약과 활동 기록 관리</dd></div>
          <div><dt className="font-semibold">유지 항목</dt><dd>이름, 기수, 학번, 이메일, 개인 시간표, 소속 팀·세션, 예약·합주 참여 기록, 설정한 푸시 알림 구독 정보</dd></div>
          <div><dt className="font-semibold">보유 기간</dt><dd>2028학년도 겨울공연 종료 후 30일 이내에 개인정보를 파기합니다. 동의를 철회하면 관련 개인정보를 파기합니다.</dd></div>
          <div><dt className="font-semibold">동의 거부</dt><dd>{record.accepted_at && !accepted
            ? "개정 안내에 동의하지 않아도 기존 동의는 유효하며, 이전 보유 기간이 적용됩니다."
            : "동의하지 않아도 기한까지 기존 서비스를 이용할 수 있습니다. 기한 후에는 기존 계정과 활동 기록을 유지할 수 없습니다."}</dd></div>
        </dl>
      </section>
      {accepted ? <p role="status" className="text-sm font-semibold">활동 연장 동의가 저장됐습니다.</p>
        : expired ? <p className="text-sm font-semibold">동의 기간이 종료됐습니다.</p>
        : <label className="flex items-start gap-2 text-sm font-semibold">
          <input type="checkbox" checked={checked} disabled={saving} onChange={(event) => setChecked(event.target.checked)} className="mt-1 shrink-0 accent-[#ff665a]" />
          개정 개인정보 수집·이용에 동의합니다.
        </label>}
      {error && <p role="alert" className="mt-2 text-sm">{error}</p>}
      <div className="mt-4 flex flex-wrap justify-end gap-2">
        <button type="button" disabled={saving} onClick={close} className="rounded-lg border border-current/20 px-3 py-2 text-sm">{accepted || expired ? "닫기" : "나중에"}</button>
        {!accepted && !expired && <button type="button" disabled={!checked || saving} onClick={() => void accept()}
          className="rounded-lg bg-slate-800 px-3 py-2 text-sm font-semibold text-white disabled:opacity-50">{saving ? "저장 중" : "계속 활동하기"}</button>}
      </div>
    </dialog>}
  </>;
}
