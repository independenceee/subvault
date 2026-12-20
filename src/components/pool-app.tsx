"use client";

import { useCallback, useEffect, useMemo, useState } from "react";
import { BrowserWallet, deserializeAddress } from "@meshsdk/core";
import {
  getDeployment,
  getProvider,
  getProviderKeyHash,
  type PoolDeployment,
} from "../lib/pool/config";
import {
  fetchPool,
  type MemberState,
  type PoolRecord,
} from "../lib/pool/state";
import {
  cancel,
  charge,
  deployReferenceScript,
  feeForCycle,
  initializePool,
  subscribe,
  tierForCycles,
  topUp,
} from "../lib/pool/transactions";

type Notice = { kind: "info" | "ok" | "err"; text: string } | null;

const short = (value: string, size = 8) =>
  value.length > size * 2 ? `${value.slice(0, size)}…${value.slice(-size)}` : value;

const formatAda = (lovelace: bigint) =>
  (Number(lovelace) / 1e6).toLocaleString("vi-VN", { maximumFractionDigits: 2 });

const messageOf = (error: unknown) =>
  error instanceof Error ? error.message : String(error);

const formatWhen = (ms: number) =>
  new Date(ms).toLocaleString("vi-VN", { hour12: false });

export default function PoolApp() {
  const [wallet, setWallet] = useState<BrowserWallet | null>(null);
  const [walletAddress, setWalletAddress] = useState("");
  const [wallets, setWallets] = useState<Array<{ id: string; name: string; icon?: string }>>([]);
  const [walletMenu, setWalletMenu] = useState(false);
  const [deployment, setDeployment] = useState<PoolDeployment | null>(null);
  const [pool, setPool] = useState<PoolRecord | null>(null);
  const [loading, setLoading] = useState(true);
  const [busy, setBusy] = useState<string | null>(null);
  const [notice, setNotice] = useState<Notice>(null);
  const [selected, setSelected] = useState<number[]>([]);
  const [deposit, setDeposit] = useState("12");
  const [topUpInputs, setTopUpInputs] = useState<Record<number, string>>({});
  const [log, setLog] = useState<Array<{ label: string; tx: string }>>([]);

  const refresh = useCallback(async () => {
    setLoading(true);
    try {
      const nextDeployment = await getDeployment();
      setDeployment(nextDeployment);
      const nextPool = await fetchPool();
      setPool(nextPool ?? null);
      setSelected((current) =>
        nextPool
          ? current.filter((id) => nextPool.state.members.some((member) => member.id === id))
          : [],
      );
    } catch (error) {
      setNotice({ kind: "err", text: messageOf(error) });
    } finally {
      setLoading(false);
    }
  }, []);

  // Đọc dữ liệu trình duyệt và giờ ở client sau mount (không chặn prerender),
  // tự làm mới trạng thái "đến hạn" mỗi 15 giây. setTimeout tránh setState
  // đồng bộ ngay trong effect.
  const [now, setNow] = useState(0);
  useEffect(() => {
    // Tải dữ liệu ban đầu sau mount là chủ đích; refresh đặt loading ngay.
    // eslint-disable-next-line react-hooks/set-state-in-effect
    void refresh();
    const kick = setTimeout(() => {
      setWallets(BrowserWallet.getInstalledWallets());
      setNow(Date.now());
    }, 0);
    const timer = setInterval(() => setNow(Date.now()), 15_000);
    return () => {
      clearTimeout(kick);
      clearInterval(timer);
    };
  }, [refresh]);
  const members = useMemo(() => pool?.state.members ?? [], [pool]);
  const dueMembers = useMemo(
    () => members.filter((member) => member.nextChargeAt <= now),
    [members, now],
  );
  // Thành viên đủ số dư trả phí kỳ tới mới thu được.
  const canPay = useCallback(
    (member: MemberState) =>
      member.balance >= feeForCycle(deployment?.baseFee ?? BigInt(0), member.paidCycles),
    [deployment],
  );
  const chargeableDue = useMemo(() => dueMembers.filter(canPay), [dueMembers, canPay]);
  const providerKey = useMemo(() => {
    try {
      return getProviderKeyHash();
    } catch {
      return undefined;
    }
  }, []);
  // Ví đang kết nối có phải ví provider đã cấu hình không.
  const isProvider = useMemo(() => {
    if (!walletAddress || !providerKey) return false;
    try {
      return deserializeAddress(walletAddress).pubKeyHash === providerKey;
    } catch {
      return false;
    }
  }, [walletAddress, providerKey]);
  async function connect(id: string) {
    try {
      const instance = await BrowserWallet.enable(id);
      setWallet(instance);
      setWalletAddress(await instance.getChangeAddress());
      setWalletMenu(false);
      setNotice({ kind: "ok", text: "Ví đã kết nối." });
    } catch (error) {
      setNotice({ kind: "err", text: messageOf(error) });
    }
  }

  async function waitForTx(tx: string): Promise<boolean> {
    const provider = getProvider();
    for (let attempt = 0; attempt < 45; attempt += 1) {
      try {
        const info = await provider.fetchTxInfo(tx);
        if (info.block) return true;
      } catch {
        // TX có thể còn trong mempool.
      }
      await new Promise((resolve) => setTimeout(resolve, 4000));
    }
    return false;
  }

  async function runTx(label: string, action: () => Promise<string>) {
    setBusy(label);
    setNotice({ kind: "info", text: `${label}: chờ ví ký…` });
    try {
      const tx = await action();
      setLog((current) => [{ label, tx }, ...current].slice(0, 8));
      setNotice({ kind: "info", text: `${label}: đã gửi ${short(tx, 10)}, chờ xác nhận…` });
      const confirmed = await waitForTx(tx);
      setNotice({
        kind: confirmed ? "ok" : "err",
        text: confirmed
          ? `${label}: xác nhận on-chain (${short(tx, 10)})`
          : `${label}: chưa thấy trên chain (${short(tx, 10)})`,
      });
      await refresh();
    } catch (error) {
      setNotice({ kind: "err", text: `${label}: ${messageOf(error)}` });
    } finally {
      setBusy(null);
    }
  }

  function toggle(memberId: number) {
    setSelected((current) =>
      current.includes(memberId)
        ? current.filter((id) => id !== memberId)
        : [...current, memberId],
    );
  }

  const selectedMembers = members.filter((member) => selected.includes(member.id));
  const selectedFee = selectedMembers.reduce(
    (sum, member) => sum + feeForCycle(deployment?.baseFee ?? BigInt(0), member.paidCycles),
    BigInt(0),
  );
  const selectedPayable = selectedMembers.every(canPay);
  const poolCoversFee =
    pool !== null && pool.lovelace - selectedFee >= (deployment?.reserve ?? BigInt(0));

  return (
    <div className="shell">
      <header className="masthead">
        <div className="wordmark">
          <span className="wordmark-mark" aria-hidden="true">₳</span>
          <span>
            <b>PoolVault</b>
            <small>web3 subscription vault · pooled state</small>
          </span>
        </div>
        <div className="masthead-actions">
          <span className="network-tag">
            <span className="network-dot" /> Preprod
          </span>
          {isProvider && <span className="provider-tag">provider</span>}
          <button className="btn btn-quiet wallet-trigger" onClick={() => setWalletMenu((open) => !open)}>
            {wallet ? short(walletAddress, 6) : "Kết nối ví"}
            <span className="chevron">▾</span>
          </button>
          {walletMenu && (
            <div className="wallet-dropdown">
              <span className="dropdown-label">CIP-30 ví khả dụng</span>
              {wallets.length === 0 && <p className="dropdown-empty">Không thấy ví nào. Cài extension CIP-30.</p>}
              {wallets.map((option) => (
                <button key={option.id} onClick={() => void connect(option.id)}>
                  {option.icon ? (
                    // eslint-disable-next-line @next/next/no-img-element -- icon ví nhỏ, không cần tối ưu ảnh
                    <img src={option.icon} alt="" />
                  ) : (
                    <span className="wallet-glyph">{option.name.slice(0, 1)}</span>
                  )}
                  {option.name}
                </button>
              ))}
            </div>
          )}
        </div>
      </header>

      <section className="hero">
        <p className="eyebrow"><span /> ONE UTxO · MANY MEMBERS</p>
        <h1>Subscription pool</h1>
        <p className="hero-copy">
          Toàn bộ thành viên nằm trong một UTxO trạng thái. Thu phí 15 gói chỉ tốn một
          lần chạy script, không cần withdraw-zero.
        </p>
      </section>

      <section className="strip">
        <article className="tile">
          <span className="tile-label">Pool ADA</span>
          <b className="tile-value">{pool ? formatAda(pool.lovelace) : "—"}</b>
          <span className="tile-note">ADA giữ trong pool</span>
        </article>
        <article className="tile">
          <span className="tile-label">Thành viên</span>
          <b className="tile-value">{pool ? members.length : "—"}</b>
          <span className="tile-note">next id #{pool?.state.nextId ?? "—"}</span>
        </article>
        <article className="tile">
          <span className="tile-label">Đến hạn</span>
          <b className="tile-value accent">{pool ? dueMembers.length : "—"}</b>
          <span className="tile-note">có thể thu ngay</span>
        </article>
        <article className="tile">
          <span className="tile-label">Phí batch 3 gói</span>
          <b className="tile-value">0,341</b>
          <span className="tile-note">ADA đã đo trên Preprod</span>
        </article>
      </section>

      {notice && (
        <div className={`notice ${notice.kind}`}>
          <span>{notice.text}</span>
          <button onClick={() => setNotice(null)} aria-label="Đóng">×</button>
        </div>
      )}

      <section className="grid">
        <article className="panel">
          <header className="panel-head">
            <h2>Thu phí theo lô</h2>
            <span className="badge">{chargeableDue.length}/{dueMembers.length} thu được</span>
          </header>
          <p className="panel-copy">
            Chọn các thành viên đến hạn. Một giao dịch xử lý tất cả, pool chỉ có một
            input/output.
          </p>
          <div className="due-list">
            {dueMembers.length === 0 && <p className="empty">Chưa có thành viên nào đến hạn.</p>}
            {dueMembers.map((member) => (
              <label
                key={member.id}
                className={`due-row ${canPay(member) ? "" : "due-row-blocked"}`}
              >
                <input
                  type="checkbox"
                  checked={selected.includes(member.id)}
                  disabled={!canPay(member)}
                  onChange={() => toggle(member.id)}
                />
                <span className="due-id">#{member.id}</span>
                <span className="due-tier">{tierForCycles(member.paidCycles)}</span>
                <span className="due-fee">
                  {formatAda(feeForCycle(deployment?.baseFee ?? BigInt(0), member.paidCycles))} ADA
                </span>
                {!canPay(member) && <span className="due-warn">thiếu số dư</span>}
              </label>
            ))}
          </div>
          <footer className="panel-foot">
            <span>
              Tổng phí: <b>{formatAda(selectedFee)} ADA</b>
              {!poolCoversFee && <span className="foot-warn"> · pool không đủ ADA</span>}
              {selected.length > 0 && !selectedPayable && (
                <span className="foot-warn"> · có thành viên thiếu số dư</span>
              )}
            </span>
            <button
              className="btn btn-primary"
              disabled={
                !wallet || !selected.length || busy !== null || !selectedPayable || !poolCoversFee
              }
              onClick={() =>
                void runTx(`Thu phí ${selected.length} thành viên`, () =>
                  charge(wallet!, selected),
                )
              }
            >
              {busy === `Thu phí ${selected.length} thành viên` ? "Đang xử lý…" : `Charge ${selected.length || ""}`}
            </button>
          </footer>
        </article>

        <article className="panel">
          <header className="panel-head">
            <h2>Đăng ký thành viên</h2>
            <span className="badge">#{pool?.state.nextId ?? "?"}</span>
          </header>
          <p className="panel-copy">
            Nạp ADA vào pool làm số dư ban đầu; nhận thẻ user CIP-68 #222; phí kỳ đầu
            trả provider.
          </p>
          <label className="field">
            <span>Nạp vào pool (ADA)</span>
            <input
              inputMode="decimal"
              value={deposit}
              onChange={(event) => setDeposit(event.target.value)}
              placeholder="12"
            />
          </label>
          <footer className="panel-foot">
            <span className="hint">Phí kỳ đầu 10 ADA trả provider</span>
            <button
              className="btn btn-primary"
              disabled={!wallet || busy !== null}
              onClick={() => void runTx("Đăng ký thành viên", () => subscribe(wallet!, deposit))}
            >
              Subscribe
            </button>
          </footer>
        </article>
      </section>

      <section className="panel table-panel">
        <header className="panel-head">
          <h2>Thành viên</h2>
          <button className="btn btn-quiet" onClick={() => void refresh()} disabled={loading}>
            {loading ? "Đang tải…" : "Làm mới"}
          </button>
        </header>
        <div className="table-wrap">
          <table>
            <thead>
              <tr>
                <th>#</th>
                <th>Owner</th>
                <th>Số dư</th>
                <th>Kỳ đã trả</th>
                <th>Hạng</th>
                <th>Thu kế tiếp</th>
                <th>Trạng thái</th>
                <th>
                  <span className="sr-only">Thao tác</span>
                </th>
              </tr>
            </thead>
            <tbody>
              {members.length === 0 && (
                <tr>
                  <td colSpan={8} className="empty">
                    {pool ? "Pool chưa có thành viên." : "Pool chưa khởi tạo."}
                  </td>
                </tr>
              )}
              {members.map((member) => (
                <MemberRow
                  key={member.id}
                  member={member}
                  now={now}
                  baseFee={deployment?.baseFee ?? BigInt(0)}
                  busy={busy !== null}
                  walletReady={Boolean(wallet)}
                  topUpValue={topUpInputs[member.id] ?? "5"}
                  onTopUpChange={(value) =>
                    setTopUpInputs((current) => ({ ...current, [member.id]: value }))
                  }
                  onTopUp={() =>
                    void runTx(`Nạp cho #${member.id}`, () =>
                      topUp(wallet!, member.id, topUpInputs[member.id] ?? "5"),
                    )
                  }
                  onCancel={() =>
                    void runTx(`Hủy thành viên #${member.id}`, () =>
                      cancel(wallet!, member.id),
                    )
                  }
                />
              ))}
            </tbody>
          </table>
        </div>
      </section>

      <section className="panel ops-panel">
        <header className="panel-head">
          <h2>Vận hành deployment</h2>
          {deployment && <span className="mono">{short(deployment.scriptHash, 10)}</span>}
        </header>
        <p className="panel-copy">
          Khởi tạo pool một lần bằng seed UTxO, và đăng ký CIP-33 reference script để
          giảm phí witness.
        </p>
        <div className="ops-actions">
          {!pool && (
            <button
              className="btn btn-primary"
              disabled={!wallet || busy !== null}
              onClick={() => void runTx("Khởi tạo pool", () => initializePool(wallet!))}
            >
              Khởi tạo pool
            </button>
          )}
          <button
            className="btn btn-quiet"
            disabled={!wallet || busy !== null || Boolean(deployment?.reference)}
            onClick={() => void runTx("Deploy reference script", () => deployReferenceScript(wallet!))}
          >
            Deploy reference script
          </button>
          <span className="hint">
            {deployment?.reference
              ? `Reference: ${deployment.reference.txHash.slice(0, 12)}…#${deployment.reference.outputIndex}`
              : "Reference: inline script"}
          </span>
        </div>
      </section>

      {log.length > 0 && (
        <section className="activity">
          <h2>Giao dịch gần đây</h2>
          <ul>
            {log.map((entry) => (
              <li key={entry.tx}>
                <span className="log-dot" />
                <span className="log-label">{entry.label}</span>
                <a
                  className="mono"
                  href={`https://preprod.cexplorer.io/tx/${entry.tx}`}
                  target="_blank"
                  rel="noreferrer"
                >
                  {short(entry.tx, 10)}
                </a>
              </li>
            ))}
          </ul>
        </section>
      )}

      <footer className="footer">
        <span>Pooled state machine · Aiken V3 · MeshJS</span>
        <span className="mono">{deployment?.poolAddress ? short(deployment.poolAddress, 12) : ""}</span>
      </footer>
    </div>
  );
}

function MemberRow({
  member,
  now,
  baseFee,
  busy,
  walletReady,
  topUpValue,
  onTopUpChange,
  onTopUp,
  onCancel,
}: {
  member: MemberState;
  now: number;
  baseFee: bigint;
  busy: boolean;
  walletReady: boolean;
  topUpValue: string;
  onTopUpChange: (value: string) => void;
  onTopUp: () => void;
  onCancel: () => void;
}) {
  const due = member.nextChargeAt <= now;
  return (
    <tr>
      <td className="mono">#{member.id}</td>
      <td className="mono">{short(member.owner, 6)}</td>
      <td className="amount">{formatAda(member.balance)} ADA</td>
      <td>{member.paidCycles}</td>
      <td>
        <span className={`tier tier-${tierForCycles(member.paidCycles).toLowerCase()}`}>
          {tierForCycles(member.paidCycles)}
        </span>
      </td>
      <td className="when">{formatWhen(member.nextChargeAt)}</td>
      <td>
        <span
          className={`status ${due && member.balance >= feeForCycle(baseFee, member.paidCycles) ? "due" : due ? "insufficient" : "active"}`}
        >
          {due
            ? member.balance >= feeForCycle(baseFee, member.paidCycles)
              ? "đến hạn"
              : "thiếu số dư"
            : "đang chạy"}
        </span>
        <small className="fee-note">
          phí {formatAda(feeForCycle(baseFee, member.paidCycles))} ADA
        </small>
      </td>
      <td>
        <div className="row-actions">
          <input
            className="mini-input"
            inputMode="decimal"
            value={topUpValue}
            onChange={(event) => onTopUpChange(event.target.value)}
            aria-label={`Số ADA nạp cho thành viên ${member.id}`}
          />
          <button className="btn btn-mini" disabled={!walletReady || busy} onClick={onTopUp}>
            Nạp
          </button>
          <button className="btn btn-mini danger" disabled={!walletReady || busy} onClick={onCancel}>
            Hủy
          </button>
        </div>
      </td>
    </tr>
  );
}
