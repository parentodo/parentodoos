"use strict";

require("./src/telemetry");

const admin = require("firebase-admin");

admin.initializeApp();

const todos = require("./src/index-todos");
const members = require("./src/index-members");
const invites = require("./src/index-invites");
const notifications = require("./src/index-notifications");

exports.commitChainShift = todos.commitChainShift;
exports.createCustomTodos = todos.createCustomTodos;
exports.resolveCustomTodoWindow = todos.resolveCustomTodoWindow;
exports.transitionTodoStatus = todos.transitionTodoStatus;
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
exports.purgeExpiredArchivedTodos = notifications.purgeExpiredArchivedTodos;
exports.purgeExpiredTerminalOperations = notifications.purgeExpiredTerminalOperations;
exports.purgeExpiredDeletedFamilies = notifications.purgeExpiredDeletedFamilies;
exports.resumePendingAnchorRecalculations = notifications.resumePendingAnchorRecalculations;
exports.purgeExpiredAnchorRecalculations = notifications.purgeExpiredAnchorRecalculations;
exports.onMemberUpdatedParentodoDev = notifications.onMemberUpdatedParentodoDev;
exports.onMemberUpdatedParentodoProd = notifications.onMemberUpdatedParentodoProd;
exports.onMemberDeletedParentodoDev = notifications.onMemberDeletedParentodoDev;
exports.onMemberDeletedParentodoProd = notifications.onMemberDeletedParentodoProd;
exports.onGuideUpdatedParentodoDev = notifications.onGuideUpdatedParentodoDev;
exports.onGuideUpdatedParentodoProd = notifications.onGuideUpdatedParentodoProd;
if (notifications.onMemberUpdatedEmulator) {
  exports.onMemberUpdatedEmulator = notifications.onMemberUpdatedEmulator;
  exports.onMemberDeletedEmulator = notifications.onMemberDeletedEmulator;
}
