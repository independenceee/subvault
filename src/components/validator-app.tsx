"use client";

import { useCallback, useEffect, useMemo, useState } from "react";
import { BrowserWallet, deserializeAddress, serializeData } from "@meshsdk/core";
import { getUtxoMinLovelace } from "@meshsdk/transaction";
import {
  getDeployment,
  getProvider,
  getProviderKeyHash,
  lovelaceAsset,
  type ValidatorDeployment,
} from "../lib/validator/config";
import {
  encodeVaultState,
  fetchValidator,
  userUnit,
  type MemberState,
  type ValidatorRecord,
} from "../lib/validator/state";
import {
  cancel,
  charge,
  deployReferenceScript,
  feeForCycle,
  initializeValidator,
  subscribe,
  tierForCycles,
  topUp,
} from "../lib/validator/transactions";

type Notice = { kind: "info" | "ok" | "err"; text: string } | null;
type MemberStatus = "active" | "due" | "insufficient";

const short = (value: string, size = 8) =>
  value.length > size * 2 ? `${value.slice(0, size)}…${value.slice(-size)}` : value;

const formatAda = (lovelace: bigint) =>
  (Number(lovelace) / 1e6).toLocaleString("vi-VN", { maximumFractionDigits: 2 });

const messageOf = (error: unknown) =>
  error instanceof Error ? error.message : String(error);

const formatWhen = (ms: number) =>
  new Date(ms).toLocaleString("vi-VN", { hour12: false });

// Đếm ngược mm:ss (hoặc hh:mm:ss khi còn hơn 1 giờ).
const countdown = (target: number, now: number) => {
  const seconds = Math.max(0, Math.floor((target - now) / 1000));
  const h = Math.floor(seconds / 3600);
  const m = Math.floor((seconds % 3600) / 60);
  const s = seconds % 60;
  const mm = String(m).padStart(2, "0");
  const ss = String(s).padStart(2, "0");
  return h > 0 ? `${h}:${mm}:${ss}` : `${mm}:${ss}`;
};

export default function ValidatorApp() {
  const [wallet, setWallet] = useState<BrowserWallet | null>(null);
  const [walletAddress, setWalletAddress] = useState("");
  const [walletUnits, setWalletUnits] = useState<Set<string>>(new Set());
  const [wallets, setWallets] = useState<Array<{ id: string; name: string; icon?: string }>>([]);
  const [walletMenu, setWalletMenu] = useState(false);
  const [deployment, setDeployment] = useState<ValidatorDeployment | null>(null);
  const [validator, setValidator] = useState<ValidatorRecord | null>(null);
  const [coinsPerUtxoSize, setCoinsPerUtxoSize] = useState<number | null>(null);
  const [loading, setLoading] = useState(true);
  const [busy, setBusy] = useState<string | null>(null);
  const [notice, setNotice] = useState<Notice>(null);
  const [selected, setSelected] = useState<number[]>([]);
  const [deposit, setDeposit] = useState("12");
  const [topUpInputs, setTopUpInputs] = useState<Record<number, string>>({});
  const [query, setQuery] = useState("");
  const [view, setView] = useState<"member" | "provider">("member");
  const [tab, setTab] = useState<"all" | MemberStatus>("all");
  const [log, setLog] = useState<Array<{ label: string; tx: string }>>([]);

  // Đọc giờ ở client (sau mount), làm mới mỗi 15 giây cho đếm ngược/đến hạn.
  const [now, setNow] = useState(0);

  const refresh = useCallback(async () => {
    setLoading(true);
    try {
      const nextDeployment = await getDeployment();
      setDeployment(nextDeployment);
      const [nextValidator, parameters] = await Promise.all([
        fetchValidator(),
        getProvider().fetchProtocolParameters(),
      ]);
      setValidator(nextValidator ?? null);
      setCoinsPerUtxoSize(parameters.coinsPerUtxoSize);
      setSelected((current) =>
        nextValidator
          ? current.filter((id) => nextValidator.state.members.some((member) => member.id === id))
          : [],
      );
    } catch (error) {
      setNotice({ kind: "err", text: messageOf(error) });
    } finally {
      setLoading(false);
    }
  }, []);

  const syncWalletUnits = useCallback(async (instance: BrowserWallet | null) => {
    if (!instance) {
      setWalletUnits(new Set());
      return;
    }
    const balance = await instance.getBalance();
    setWalletUnits(
      new Set(balance.filter((asset) => BigInt(asset.quantity) > 0).map((asset) => asset.unit)),
    );
  }, []);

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

  const members = useMemo(() => validator?.state.members ?? [], [validator]);
  const canPay = useCallback(
    (member: MemberState) =>
      member.balance >= feeForCycle(deployment?.baseFee ?? BigInt(0), member.paidCycles),
    [deployment],
  );
  // Phân loại 3 trạng thái theo đề: còn hạn / đến hạn đủ số dư / đến hạn thiếu.
  const statusOf = useCallback(
    (member: MemberState): MemberStatus =>
      member.nextChargeAt > now ? "active" : canPay(member) ? "due" : "insufficient",
    [now, canPay],
  );
  const dueMembers = useMemo(
    () => members.filter((member) => statusOf(member) !== "active"),
    [members, statusOf],
  );
  const chargeableDue = useMemo(
    () => dueMembers.filter((member) => statusOf(member) === "due"),
    [dueMembers, statusOf],
  );
  const walletMembers = useMemo(() => {
    if (!deployment || !walletUnits.size) return [];
    return members.filter((member) => walletUnits.has(userUnit(deployment.scriptHash, member.id)));
  }, [members, walletUnits, deployment]);
  const filteredMembers = useMemo(() => {
    const needle = query.trim().replace(/^#/, "");
    // Cổng khách hàng chỉ hiện thẻ hội viên của ví đang kết nối.
    const source = view === "member" ? walletMembers : members;
    return source.filter((member) => {
      const status = statusOf(member);
      const matchesTab = tab === "all" || status === tab;
      const matchesQuery =
        !needle ||
        String(member.id) === needle ||
        String(member.id).includes(needle) ||
        member.owner.toLowerCase().includes(needle.toLowerCase());
      return matchesTab && matchesQuery;
    });
  }, [members, walletMembers, view, query, tab, statusOf]);
  const selectedMembers = members.filter((member) => selected.includes(member.id));
  const selectedFee = selectedMembers.reduce(
    (sum, member) => sum + feeForCycle(deployment?.baseFee ?? BigInt(0), member.paidCycles),
    BigInt(0),
  );
  const selectedPayable = selectedMembers.every(canPay);
  // Trạng thái validator kế tiếp nếu thu lựa chọn hiện tại, để tính min-UTxO động.
  const nextValidatorAda = validator ? validator.lovelace - selectedFee : BigInt(0);
  // Min-UTxO của validator output sau khi thu lựa chọn hiện tại (datum lớn dần
  // theo số thành viên) - phải đủ để duy trì continuing output.
  const minimumContinuing = (() => {
    if (!validator || !deployment || !coinsPerUtxoSize || !selectedMembers.length) {
      return deployment?.reserve ?? BigInt(0);
    }
    const nextState = {
      nextId: validator.state.nextId,
      members: validator.state.members.map((member) => {
        if (!selected.includes(member.id)) return member;
        const fee = feeForCycle(deployment.baseFee, member.paidCycles);
        return {
          ...member,
          balance: member.balance - fee,
          paidCycles: member.paidCycles + 1,
          nextChargeAt: now + deployment.cycleMs,
        };
      }),
    };
    const tokens = validator.utxo.output.amount.filter((asset) => asset.unit !== "lovelace");
    const minimum = getUtxoMinLovelace(
      {
        address: deployment.validatorAddress,
        amount: [lovelaceAsset(nextValidatorAda), ...tokens],
        plutusData: serializeData(encodeVaultState(nextState), "JSON"),
      },
      coinsPerUtxoSize,
    );
    return minimum > deployment.reserve ? minimum : deployment.reserve;
  })();
  const validatorCoversFee = validator !== null && nextValidatorAda >= minimumContinuing;

  const providerKey = useMemo(() => {
    try {
      return getProviderKeyHash();
    } catch {
      return undefined;
    }
  }, []);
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
      await syncWalletUnits(instance);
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
        // TX có thể còn trong memvalidator.
      }
      await new Promise((resolve) => setTimeout(resolve, 4000));
    }
    return false;
  }

  async function runTx(label: string, action: () => Promise<string>) {
    if (busy) return;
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
      await syncWalletUnits(wallet);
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

  const tabCounts = {
    all: members.length,
    active: members.filter((member) => statusOf(member) === "active").length,
    due: members.filter((member) => statusOf(member) === "due").length,
    insufficient: members.filter((member) => statusOf(member) === "insufficient").length,
  };

  return (
    <div className="shell">
      <header className="masthead">
        <div className="wordmark">
          <span className="wordmark-mark" aria-hidden="true">₳</span>
          <span>
            <b>Vault Validator</b>
            <small>web3 subscription vault · on-chain state</small>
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
        <h1>Subscription vault</h1>
        <p className="hero-copy">
          Toàn bộ thành viên nằm trong một UTxO trạng thái. Thu phí 15 gói chỉ tốn một
          lần chạy script, không cần withdraw-zero.
        </p>
      </section>

      <nav className="view-switch" aria-label="Chế độ xem">
        <button
          className={view === "member" ? "selected" : ""}
          onClick={() => setView("member")}
        >
          Cổng khách hàng
        </button>
        <button
          className={view === "provider" ? "selected" : ""}
          onClick={() => setView("provider")}
        >
          Bảng điều khiển provider
        </button>
      </nav>

      <section className="strip">
        <article className="tile">
          <span className="tile-label">Validator ADA</span>
          <b className="tile-value">{validator ? formatAda(validator.lovelace) : "—"}</b>
          <span className="tile-note">ADA giữ trong validator</span>
        </article>
        <article className="tile">
          <span className="tile-label">Thành viên</span>
          <b className="tile-value">{validator ? members.length : "—"}</b>
          <span className="tile-note">next id #{validator?.state.nextId ?? "—"}</span>
        </article>
        <article className="tile">
          <span className="tile-label">Đến hạn thu được</span>
          <b className="tile-value accent">{validator ? chargeableDue.length : "—"}</b>
          <span className="tile-note">{validator ? `${tabCounts.insufficient} thiếu số dư` : "có thể thu ngay"}</span>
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

      {view === "member" && walletMembers.length > 0 && (
        <section className="cards">
          {walletMembers.map((member) => (
            <article key={member.id} className={`member-card tier-edge-${tierForCycles(member.paidCycles).toLowerCase()}`}>
              <header>
                <span className="card-label">CIP-68 MEMBERSHIP</span>
                <span className={`tier tier-${tierForCycles(member.paidCycles).toLowerCase()}`}>
                  {tierForCycles(member.paidCycles)}
                </span>
              </header>
              <b className="card-id">Member #{member.id}</b>
              <div className="card-stats">
                <span>
                  <small>Số dư</small>
                  {formatAda(member.balance)} ADA
                </span>
                <span>
                  <small>Kỳ đã trả</small>
                  {member.paidCycles}
                </span>
                <span>
                  <small>Phí kỳ tới</small>
                  {formatAda(feeForCycle(deployment?.baseFee ?? BigInt(0), member.paidCycles))} ADA
                </span>
              </div>
              <footer>
                <span className="card-countdown">
                  {member.nextChargeAt > now ? "Thu tiếp sau" : "Đã đến hạn"} {countdown(member.nextChargeAt, now)}
                </span>
                <span className="mono">{short(member.owner, 5)}</span>
              </footer>
            </article>
          ))}
        </section>
      )}

      <section className="grid">
        {view === "provider" && (
        <article className="panel">
          <header className="panel-head">
            <h2>Thu phí theo lô</h2>
            <span className="badge">{chargeableDue.length}/{dueMembers.length} thu được</span>
          </header>
          <p className="panel-copy">
            Chọn các thành viên đến hạn. Một giao dịch xử lý tất cả, validator chỉ có một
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
              {!validatorCoversFee && <span className="foot-warn"> · validator không đủ ADA</span>}
              {selected.length > 0 && !selectedPayable && (
                <span className="foot-warn"> · có thành viên thiếu số dư</span>
              )}
            </span>
            <button
              className="btn btn-primary"
              disabled={
                !wallet || !selected.length || busy !== null || !selectedPayable || !validatorCoversFee
              }
              onClick={() =>
                void runTx(`Thu phí ${selected.length} thành viên`, () =>
                  charge(wallet!, selected),
                )
              }
            >
              Charge {selected.length || ""}
            </button>
          </footer>
        </article>
        )}

        <article className="panel">
          <header className="panel-head">
            <h2>Đăng ký thành viên</h2>
            <span className="badge">#{validator?.state.nextId ?? "?"}</span>
          </header>
          <p className="panel-copy">
            Nạp ADA vào validator làm số dư ban đầu; nhận thẻ user CIP-68 #222; phí kỳ đầu
            trả provider.
          </p>
          <label className="field">
            <span>Nạp vào validator (ADA)</span>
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
        <header className="panel-head table-head">
          <h2>{view === "member" ? "Thẻ hội viên của bạn" : "Danh sách thuê bao"}</h2>
          {view === "provider" && (
            <input
              className="search-input"
              placeholder="Tìm theo Member # hoặc owner…"
              value={query}
              onChange={(event) => setQuery(event.target.value)}
            />
          )}
          <button className="btn btn-quiet" onClick={() => void refresh()} disabled={loading}>
            {loading ? "Đang tải…" : "Làm mới"}
          </button>
        </header>
        {view === "provider" && (
        <div className="tabs">
          {(
            [
              ["all", "Tất cả"],
              ["active", "Còn hạn"],
              ["due", "Đến hạn · đủ số dư"],
              ["insufficient", "Đến hạn · thiếu số dư"],
            ] as Array<[typeof tab, string]>
          ).map(([value, label]) => (
            <button
              key={value}
              className={`tab ${tab === value ? "selected" : ""}`}
              onClick={() => setTab(value)}
            >
              {label}
              <span>{tabCounts[value]}</span>
            </button>
          ))}
        </div>
        )}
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
              {filteredMembers.length === 0 && (
                <tr>
                  <td colSpan={8} className="empty">
                    {validator ? "Không có thành viên khớp bộ lọc." : "Validator chưa khởi tạo."}
                  </td>
                </tr>
              )}
              {filteredMembers.map((member) => (
                <MemberRow
                  key={member.id}
                  member={member}
                  status={statusOf(member)}
                  now={now}
                  busy={busy !== null}
                  walletReady={Boolean(wallet)}
                  holdsCard={walletMembers.some((item) => item.id === member.id)}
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
                  onCharge={() =>
                    void runTx(`Thu phí #${member.id}`, () => charge(wallet!, [member.id]))
                  }
                />
              ))}
            </tbody>
          </table>
        </div>
      </section>

      {view === "provider" && (
      <section className="panel ops-panel">
        <header className="panel-head">
          <h2>Vận hành deployment</h2>
          {deployment && <span className="mono">{short(deployment.scriptHash, 10)}</span>}
        </header>
        <p className="panel-copy">
          Khởi tạo validator một lần bằng seed UTxO, và đăng ký CIP-33 reference script để
          giảm phí witness.
        </p>
        <div className="ops-actions">
          {!validator && (
            <button
              className="btn btn-primary"
              disabled={!wallet || busy !== null}
              onClick={() => void runTx("Khởi tạo validator", () => initializeValidator(wallet!))}
            >
              Khởi tạo validator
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
      )}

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
        <span>Validator state machine · Aiken V3 · MeshJS</span>
        <span className="mono">{deployment?.validatorAddress ? short(deployment.validatorAddress, 12) : ""}</span>
      </footer>
    </div>
  );
}

function MemberRow({
  member,
  status,
  now,
  busy,
  walletReady,
  holdsCard,
  topUpValue,
  onTopUpChange,
  onTopUp,
  onCancel,
  onCharge,
}: {
  member: MemberState;
  status: MemberStatus;
  now: number;
  busy: boolean;
  walletReady: boolean;
  holdsCard: boolean;
  topUpValue: string;
  onTopUpChange: (value: string) => void;
  onTopUp: () => void;
  onCancel: () => void;
  onCharge: () => void;
}) {
  const label =
    status === "active" ? "còn hạn" : status === "due" ? "đến hạn" : "thiếu số dư";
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
      <td className="when">
        {formatWhen(member.nextChargeAt)}
        {status !== "active" && <small className="countdown-note"> ({countdown(member.nextChargeAt, now)} trước)</small>}
      </td>
      <td>
        <span className={`status ${status === "active" ? "active" : status === "due" ? "due" : "insufficient"}`}>
          {label}
        </span>
      </td>
      <td>
        <div className="row-actions">
          {status === "due" && (
            <button className="btn btn-mini charge" disabled={!walletReady || busy} onClick={onCharge}>
              Thu
            </button>
          )}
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
          <button
            className="btn btn-mini danger"
            disabled={!walletReady || busy || !holdsCard}
            title={holdsCard ? undefined : "Ví không giữ thẻ 222 của thành viên này"}
            onClick={onCancel}
          >
            Hủy
          </button>
        </div>
      </td>
    </tr>
  );
}
