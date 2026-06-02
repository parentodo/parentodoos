#!/usr/bin/env node
"use strict";

function normalizeText(value) {
  return String(value || "").trim().replace(/\s+/g, " ");
}

function normalizeList(value) {
  if (!Array.isArray(value)) return [];

  return value.map(normalizeText).filter(Boolean);
}

function formatField(label, value) {
  const normalizedValue = normalizeText(value);
  if (!normalizedValue) return null;
  return `**${label}:** ${normalizedValue}`;
}

function formatClassification(classification, rationale = "") {
  const normalizedClassification = normalizeText(classification);
  if (!normalizedClassification) return null;

  const normalizedRationale = normalizeText(rationale);
  return `**Classification:** \`${normalizedClassification}\`.${
    normalizedRationale ? ` ${normalizedRationale}` : ""
  }`;
}

function formatIssueRequired(issueRequired) {
  if (issueRequired === true) return "**Issue required:** yes.";
  if (issueRequired === false) return "**Issue required:** no.";
  return null;
}

function renderReportItem(item = {}) {
  const worklistId = normalizeText(item.worklistId);
  const title = normalizeText(item.title || item.decisionItem);
  if (!worklistId || !title) {
    throw new Error("Report item rendering requires worklistId and title/decisionItem.");
  }

  const remainingQuestions = normalizeList(item.remainingQuestions);
  const lines = [
    `### ${worklistId} ${title}`,
    "",
    formatField("Decision item", item.decisionItem),
    formatField("Code state", item.codeState),
    formatClassification(item.classification, item.classificationRationale),
    formatField("Expected behavior", item.expectedBehavior),
  ].filter(Boolean);

  if (remainingQuestions.length > 0) {
    lines.push(
      `**Remaining implementation questions:** ${remainingQuestions.join(" ")}`
    );
  }

  lines.push(
    formatIssueRequired(item.issueRequired),
    formatField("GitHub issue blocker", item.issueBlocker && `\`${item.issueBlocker}\``),
    formatField("Report link", item.reportLink && `\`${item.reportLink}\``)
  );

  return `${lines.filter(Boolean).join("\n")}\n`;
}

module.exports = {
  renderReportItem,
};
