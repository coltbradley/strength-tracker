import { useEffect, useState } from "react";
import {
  getCheckinMemoryRetryStatus,
  type MemoryRetryStatus,
  retryCheckinMemory,
} from "../lib/checkinMemory";
import { getCurrentUserId } from "../lib/currentUser";
import { reportError } from "../lib/errors";
export function CheckinMemoryStatus({ ownerId }: { ownerId: string }) {
  const [status, setStatus] = useState<MemoryRetryStatus>(),
    [busy, setBusy] = useState(false);
  useEffect(() => {
    let disposed = false;
    setStatus(undefined);
    const read = () =>
      void getCheckinMemoryRetryStatus(ownerId).then((row) => {
        if (!disposed && getCurrentUserId() === ownerId) setStatus(row);
      }).catch((error) =>
        reportError(error, "read memory extraction status", { toast: false })
      );
    read();
    const timer = setInterval(read, 5000);
    return () => {
      disposed = true;
      clearInterval(timer);
    };
  }, [ownerId]);
  if (
    !status || status.state === "complete" || getCurrentUserId() !== ownerId
  ) return null;
  return (
    <div role="status" className="microcopy">
      Your check-in is saved. {status.state === "blocked"
        ? "The coach's memory update needs another attempt."
        : "The coach's memory update is waiting to retry."}
      {status.reason === "prompt_too_large" &&
        " A note is too long for automatic memory extraction."}
      <button
        type="button"
        className="btn btn-ghost"
        disabled={busy}
        onClick={() => {
          setBusy(true);
          void retryCheckinMemory(ownerId).finally(() => setBusy(false));
        }}
      >
        {busy ? "Retrying…" : "Retry memory update"}
      </button>
    </div>
  );
}
