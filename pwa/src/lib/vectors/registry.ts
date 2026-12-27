// Every function the shared vectors cover, by module and name. A vector's
// `input` is the argument list; `output` is what this function returned (or
// threw). The Swift StrengthCore port exposes the same names.
//
// Only PURE functions belong here: no settings, no clock, no randomness, no
// I/O. A function that reads a setting (stepKg, stepKgFor,
// getLoadEntryOverride) or mints an id (correctedSet) is covered by its own
// tests, not by vectors; see vectors/README.md.

import * as setLoad from "../setLoad";
import * as displayLoad from "../displayLoad";
import * as units from "../units";
import * as loadEntry from "../loadEntry";
import * as plates from "../plates";
import * as corrections from "../corrections";
import * as sessionFocus from "../sessionFocus";
import * as rpe from "../rpe";
import * as e1rm from "../e1rm";
import * as format from "../format";
import * as sections from "../sections";
import * as entries from "../entries";
import * as sessionOrder from "../sessionOrder";
import * as loadStyle from "../loadStyle";
import * as setReceipt from "../setReceipt";
import * as fuzzy from "../fuzzy";
import { settingDef, type SettingKey } from "../settings";
import type { ExerciseEntry } from "../entries";
import type { SetReceiptInput } from "../setReceipt";
import type { ResolvedPrescriptionRow, SetInsert } from "../types";

// eslint-disable-next-line @typescript-eslint/no-explicit-any
type Fn = (...args: any[]) => unknown;

export const REGISTRY: Record<string, Record<string, Fn>> = {
  setLoad: {
    buildSetLoad: setLoad.buildSetLoad,
    isAcceptedAuthoredLoad: setLoad.isAcceptedAuthoredLoad,
    provenanceForTotal: setLoad.provenanceForTotal,
    typedFromDraft: setLoad.typedFromDraft,
    shownLoadValue: setLoad.shownLoadValue,
    typedLoadCandidates: setLoad.typedLoadCandidates,
    solveTypedLoad: setLoad.solveTypedLoad,
    repairAuthoredLoad: setLoad.repairAuthoredLoad,
    constants: () => ({
      KG_PER_LB: setLoad.KG_PER_LB,
      MAX_LOAD_KG_COLUMN: setLoad.MAX_LOAD_KG_COLUMN,
      MAX_ENTERED_LOAD: setLoad.MAX_ENTERED_LOAD,
      LOAD_MISMATCH_MESSAGE: setLoad.LOAD_MISMATCH_MESSAGE,
      REPAIR_GRID: setLoad.REPAIR_GRID,
    }),
  },
  displayLoad: {
    convertedLoadValue: displayLoad.convertedLoadValue,
    formatLoad: displayLoad.formatLoad,
    formatLoadWithUnit: displayLoad.formatLoadWithUnit,
    formatTyped: displayLoad.formatTyped,
    displayLoadNumber: displayLoad.displayLoadNumber,
    loadableDefault: displayLoad.loadableDefault,
    formatSetLoad: displayLoad.formatSetLoad,
    stageLoad: displayLoad.stageLoad,
    formatPlanRef: displayLoad.formatPlanRef,
  },
  units: {
    kgToLb: units.kgToLb,
    lbToKg: units.lbToKg,
    toDisplay: units.toDisplay,
    toTypedDisplay: units.toTypedDisplay,
    stagedDisplayLoad: units.stagedDisplayLoad,
    fromDisplay: units.fromDisplay,
    toStoredKg: units.toStoredKg,
    constants: () => ({ KG_PER_LB: units.KG_PER_LB, MAX_BODYWEIGHT_KG: units.MAX_BODYWEIGHT_KG }),
  },
  loadEntry: {
    isBodyweightEquipment: loadEntry.isBodyweightEquipment,
    defaultLoadEntry: loadEntry.defaultLoadEntry,
    resolveLoadEntry: loadEntry.resolveLoadEntry,
    offersLoadEntry: loadEntry.offersLoadEntry,
    totalKg: loadEntry.totalKg,
    enteredKg: loadEntry.enteredKg,
  },
  plates: {
    plateDisplayValue: plates.plateDisplayValue,
    split: plates.split,
  },
  corrections: {
    isNoopCorrection: corrections.isNoopCorrection,
  },
  sessionFocus: {
    memberFinished: sessionFocus.memberFinished,
    supersetRoundView: sessionFocus.supersetRoundView,
    roundPlacement: sessionFocus.roundPlacement,
    circuitPlacement: sessionFocus.circuitPlacement,
    pinnedOverviewEntryKey: sessionFocus.pinnedOverviewEntryKey,
    transitionPresentation: sessionFocus.transitionPresentation,
  },
  rpe: {
    constants: () => ({
      RPE_MIN: rpe.RPE_MIN,
      RPE_MAX: rpe.RPE_MAX,
      RPE_STEP: rpe.RPE_STEP,
      RPE_FLOOR_OFFERED: rpe.RPE_FLOOR_OFFERED,
      RPE_SCALE: rpe.RPE_SCALE,
      RPE_CHOICES: rpe.RPE_CHOICES,
      SESSION_RPE_MIN: rpe.SESSION_RPE_MIN,
      SESSION_RPE_MAX: rpe.SESSION_RPE_MAX,
      SESSION_RPE_CHOICES: rpe.SESSION_RPE_CHOICES,
    }),
  },
  e1rm: {
    epleyE1rm: e1rm.epleyE1rm,
    qualifiesForE1rm: e1rm.qualifiesForE1rm,
  },
  format: {
    formatAuthoredLoad: format.formatAuthoredLoad,
    formatPlate: format.formatPlate,
    formatStoredTwin: format.formatStoredTwin,
  },
  sections: {
    normalizeSection: sections.normalizeSection,
    supersetRunIssues: sections.supersetRunIssues,
    sectionRank: sections.sectionRank,
    planEntries: sections.planEntries,
    planBlocks: sections.planBlocks,
    canonicalRowIds: sections.canonicalRowIds,
    sectionUnit: sections.sectionUnit,
    entryBand: sections.entryBand,
    blockBand: sections.blockBand,
    moveBlock: sections.moveBlock,
    moveEntry: sections.moveEntry,
  },
  entries: {
    plannedExerciseId: entries.plannedExerciseId,
    isLocalBracket: entries.isLocalBracket,
    groupRamps: entries.groupRamps,
    bracketKind: entries.bracketKind,
    workingSets: entries.workingSets,
    warmupSets: entries.warmupSets,
    targetSets: entries.targetSets,
    progressSets: entries.progressSets,
    entryMet: entries.entryMet,
    bracketFor: entries.bracketFor,
    // A JSON vector has no Set, Map or callback. These take what the screen
    // passes as plain data: the known prescription ids as an array, the done
    // entries as their keys, and supersetInfo's Map as [key, tag] pairs in
    // insertion order.
    isOrphanSet: (s: SetInsert, knownRxIds: string[]) => entries.isOrphanSet(s, new Set(knownRxIds)),
    buildEntries: entries.buildEntries,
    setsForEntry: (entry: ExerciseEntry, sets: SetInsert[], rx: ResolvedPrescriptionRow[], knownRxIds: string[]) =>
      entries.setsForEntry(entry, sets, rx, new Set(knownRxIds)),
    supersetLetter: entries.supersetLetter,
    supersetPartner: (list: ExerciseEntry[], openKey: string | null, doneKeys: string[]) =>
      entries.supersetPartner(list, openKey, (e) => doneKeys.includes(e.key)),
    supersetInfo: (list: ExerciseEntry[]) => [...entries.supersetInfo(list)],
  },
  sessionOrder: {
    reconcileEntryOrder: sessionOrder.reconcileEntryOrder,
    sessionEntryMoveIndex: sessionOrder.sessionEntryMoveIndex,
    moveSessionEntry: sessionOrder.moveSessionEntry,
    orderedEntryBlocks: sessionOrder.orderedEntryBlocks,
    blockMoveIndex: sessionOrder.blockMoveIndex,
  },
  loadStyle: {
    offersLoadStyle: loadStyle.offersLoadStyle,
    defaultLoadStyle: loadStyle.defaultLoadStyle,
    resolveLoadStyle: loadStyle.resolveLoadStyle,
    offersLoadStyleSwitch: loadStyle.offersLoadStyleSwitch,
  },
  setReceipt: {
    // The id sets arrive as arrays (JSON has no Set).
    projectSetReceipt: (input: Omit<SetReceiptInput, "serverSetIds" | "serverVoidIds"> & { serverSetIds: string[]; serverVoidIds: string[] }) =>
      setReceipt.projectSetReceipt({ ...input, serverSetIds: new Set(input.serverSetIds), serverVoidIds: new Set(input.serverVoidIds) }),
    setQueueHeld: setReceipt.setQueueHeld,
    correctionWaiting: setReceipt.correctionWaiting,
  },
  fuzzy: {
    score: fuzzy.score,
    rank: (names: string[], query: string) => fuzzy.rank(names, query, (n) => n),
  },
  settings: {
    // getSetting without its storage: what the app uses for a stored value
    // (undefined = nothing stored). The registry entry is pure; the store
    // around it (envelope, cross-tab merge, owners) is not vectored.
    read: (key: SettingKey, stored?: unknown) => {
      const d = settingDef(key);
      return (stored === undefined ? null : d.parse(stored)) ?? d.defaults();
    },
  },
};

export const MODULES = Object.keys(REGISTRY);
