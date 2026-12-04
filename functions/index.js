"use strict";

require("./src/telemetry");

const admin = require("firebase-admin");

admin.initializeApp();

const todos = require("./src/index-todos");
const members = require("./src/index-members");
const invites = require("./src/index-invites");
const notifications = require("./src/index-notifications");
const account = require("./src/index-account");

exports.commitChainShift = todos.commitChainShift;
exports.resolveCustomTodoWindow = todos.resolveCustomTodoWindow;
exports.archiveTodo = todos.archiveTodo;
exports.restoreTodo = todos.restoreTodo;
exports.hardDeleteExpiredTodo = todos.hardDeleteExpiredTodo;
exports.upgradeGuide = todos.upgradeGuide;
exports.unsubscribeGuide = todos.unsubscribeGuide;
exports.archiveMember = members.archiveMember;
exports.restoreMember = members.restoreMember;
exports.createFamilyInvite = invites.createFamilyInvite;
exports.lookupFamilyInvite = invites.lookupFamilyInvite;
exports.acceptJoinFamily = invites.acceptJoinFamily;
exports.deleteAccount = account.deleteAccount;
exports.sweepAccountDeletions = notifications.sweepAccountDeletions;
exports.purgeExpiredArchivedTodos = notifications.purgeExpiredArchivedTodos;
exports.purgeExpiredTerminalOperations = notifications.purgeExpiredTerminalOperations;
exports.purgeExpiredDeletedFamilies = notifications.purgeExpiredDeletedFamilies;
exports.purgeExpiredInvites = notifications.purgeExpiredInvites;
exports.resumePendingAnchorRecalculations = notifications.resumePendingAnchorRecalculations;
exports.purgeExpiredAnchorRecalculations = notifications.purgeExpiredAnchorRecalculations;
exports.onTodoCreatedParentodoDev = notifications.onTodoCreatedParentodoDev;
exports.onTodoCreatedParentodoProd = notifications.onTodoCreatedParentodoProd;
exports.onMemberUpdatedParentodoDev = notifications.onMemberUpdatedParentodoDev;
exports.onMemberUpdatedParentodoProd = notifications.onMemberUpdatedParentodoProd;
exports.onMemberDeletedParentodoDev = notifications.onMemberDeletedParentodoDev;
exports.onMemberDeletedParentodoProd = notifications.onMemberDeletedParentodoProd;
exports.onGuideUpdatedParentodoDev = notifications.onGuideUpdatedParentodoDev;
exports.onGuideUpdatedParentodoProd = notifications.onGuideUpdatedParentodoProd;
if (notifications.onMemberUpdatedEmulator) {
  exports.onMemberUpdatedEmulator = notifications.onMemberUpdatedEmulator;
  exports.onTodoCreatedEmulator = notifications.onTodoCreatedEmulator;
  exports.onMemberDeletedEmulator = notifications.onMemberDeletedEmulator;
}
