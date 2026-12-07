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
};

export const MODULES = Object.keys(REGISTRY);
