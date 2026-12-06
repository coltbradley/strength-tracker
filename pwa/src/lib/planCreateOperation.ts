import { getDb } from "./db";
import { getCurrentUserId, onUserChange } from "./currentUser";
import { uuid } from "./uuid";

export type PlanCreateAction =
  | "manual"
  | "duplicate"
  | "save-template"
  | "apply-template"
  | "mcp-upsert"
  | "mcp-repeat";

export interface PendingPlanCreate<T = unknown> {
  version: 1;
  ownerId: string;
  action: PlanCreateAction;
  intent: string;
  operationId: string;
  payload: T;
  createdAt: number;
}

export class PlanCreateIdentityChanged extends Error {
  constructor() {
    super("The account changed while preparing this plan operation");
    this.name = "PlanCreateIdentityChanged";
  }
}

interface Dependencies {
  getDb: typeof getDb;
  currentOwner: () => string | null;
  currentEpoch: () => number;
  createId: () => string;
  now: () => number;
}

export function planCreateOperationKey(ownerId: string, action: PlanCreateAction, intent: string): string {
  return `planCreateOperation:${ownerId}:${action}:${encodeURIComponent(intent)}`;
}

let liveOwnerEpoch = 0;
onUserChange(() => { liveOwnerEpoch++; });

export function createPlanCreateOperationStore(
  overrides: Partial<Dependencies> = {},
) {
  const deps: Dependencies = {
    getDb,
    currentOwner: getCurrentUserId,
    currentEpoch: () => liveOwnerEpoch,
    createId: uuid,
    now: Date.now,
    ...overrides,
  };

  function requireOwner(): string {
    const owner = deps.currentOwner();
    if (!owner) throw new Error("A signed-in account is required to create a planned workout");
    return owner;
  }

  async function get<T>(action: PlanCreateAction, intent: string): Promise<PendingPlanCreate<T> | undefined> {
    const ownerId = requireOwner();
    const value = await (await deps.getDb()).get("kv", planCreateOperationKey(ownerId, action, intent)) as
      | PendingPlanCreate<T>
      | undefined;
    if (deps.currentOwner() !== ownerId) throw new PlanCreateIdentityChanged();
    if (!value) return undefined;
    if (value.ownerId !== ownerId || value.action !== action || value.intent !== intent || value.version !== 1) {
      throw new Error("A saved plan operation does not match this request; cancel it before trying again");
    }
    return value;
  }

  async function getOrCreate<T>(
    action: PlanCreateAction,
    intent: string,
    buildPayload: (operationId: string) => Promise<T> | T,
  ): Promise<PendingPlanCreate<T>> {
    const ownerId = requireOwner();
    const startingEpoch = deps.currentEpoch();
    const key = planCreateOperationKey(ownerId, action, intent);
    const existing = await (await deps.getDb()).get("kv", key) as PendingPlanCreate<T> | undefined;
    if (deps.currentOwner() !== ownerId || deps.currentEpoch() !== startingEpoch) {
      throw new PlanCreateIdentityChanged();
    }
    if (existing) {
      if (existing.ownerId !== ownerId || existing.action !== action || existing.intent !== intent || existing.version !== 1) {
        throw new Error("A saved plan operation does not match this request; cancel it before trying again");
      }
      return existing;
    }

    const operationId = deps.createId();
    const payload = await buildPayload(operationId);
    if (deps.currentOwner() !== ownerId || deps.currentEpoch() !== startingEpoch) {
      throw new PlanCreateIdentityChanged();
    }
    const candidate: PendingPlanCreate<T> = {
      version: 1,
      ownerId,
      action,
      intent,
      operationId,
      payload,
      createdAt: deps.now(),
    };
    const db = await deps.getDb();
    const tx = db.transaction("kv", "readwrite");
    const concurrent = await tx.store.get(key) as PendingPlanCreate<T> | undefined;
    if (deps.currentOwner() !== ownerId || deps.currentEpoch() !== startingEpoch) {
      tx.abort();
      try { await tx.done; } catch { /* the operation was not published */ }
      throw new PlanCreateIdentityChanged();
    }
    const value = concurrent ?? candidate;
    if (!concurrent) await tx.store.put(candidate, key);
    await tx.done;
    if (value.ownerId !== ownerId || value.action !== action || value.intent !== intent || value.version !== 1) {
      throw new Error("A saved plan operation does not match this request; cancel it before trying again");
    }
    return value;
  }

  async function clear(
    action: PlanCreateAction,
    intent: string,
    operationId?: string,
  ): Promise<boolean> {
    const ownerId = requireOwner();
    const startingEpoch = deps.currentEpoch();
    const db = await deps.getDb();
    const tx = db.transaction("kv", "readwrite");
    const key = planCreateOperationKey(ownerId, action, intent);
    const current = await tx.store.get(key) as PendingPlanCreate | undefined;
    if (deps.currentOwner() !== ownerId || deps.currentEpoch() !== startingEpoch) {
      tx.abort();
      try { await tx.done; } catch { /* old owner's intent stays held */ }
      throw new PlanCreateIdentityChanged();
    }
    if (!current || (operationId && current.operationId !== operationId)) {
      await tx.done;
      return false;
    }
    await tx.store.delete(key);
    await tx.done;
    return true;
  }

  async function list<T = unknown>(action?: PlanCreateAction): Promise<PendingPlanCreate<T>[]> {
    const ownerId = requireOwner();
    const startingEpoch = deps.currentEpoch();
    const db = await deps.getDb();
    const tx = db.transaction("kv", "readonly");
    const prefix = `planCreateOperation:${ownerId}:`;
    const keys = (await tx.store.getAllKeys()).filter(
      (key): key is string => typeof key === "string" && key.startsWith(prefix),
    );
    const values = await Promise.all(keys.map(async (key) =>
      await tx.store.get(key) as PendingPlanCreate<T> | undefined
    ));
    await tx.done;
    if (deps.currentOwner() !== ownerId || deps.currentEpoch() !== startingEpoch) {
      throw new PlanCreateIdentityChanged();
    }
    return values.filter((value): value is PendingPlanCreate<T> =>
      value !== undefined && value.ownerId === ownerId && value.version === 1 &&
      (action === undefined || value.action === action)
    ).sort((a, b) => a.createdAt - b.createdAt);
  }

  return { get, getOrCreate, clear, list };
}

const planCreateOperations = createPlanCreateOperationStore();
export const getPendingPlanCreate = planCreateOperations.get;
export const getOrCreatePlanCreate = planCreateOperations.getOrCreate;
export const clearPlanCreate = planCreateOperations.clear;
export const listPendingPlanCreates = planCreateOperations.list;
