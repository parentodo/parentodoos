const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');
const test = require('node:test');

const repo = path.join(__dirname, '../..');
const originals = [
  'parentodo-ios/Parentodo/Sources/Models/DailyHabitScheduler.swift',
  'parentodo-ios/Parentodo/Sources/App/RescheduleCoordinator+Reconciliation.swift',
  'parentodo-ios/Parentodo/Sources/Store/FamilyDataStore+TodoToggle.swift',
  'parentodo-ios/Parentodo/Sources/Models/NotificationDescriptor.swift',
  'parentodo-ios/Parentodo/Sources/Models/BriefingScheduler+Descriptors.swift',
];

function replaceOnce(text, before, after) {
  assert.equal(text.split(before).length, 2, `expected one occurrence: ${before}`);
  return text.replace(before, after);
}

test('audit gate rejects baseline defects and accepts unrelated syntax', (t) => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'audit-source-gate-'));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const ios = path.join(root, 'ios');
  const scripts = path.join(ios, 'scripts');
  const models = path.join(ios, 'Parentodo', 'Sources', 'Models');
  const derived = path.join(root, 'derived');
  fs.mkdirSync(scripts, { recursive: true });
  fs.mkdirSync(derived);
  for (const name of ['check-habit-identifiers.sh', 'check-habit-identifiers.swift']) {
    fs.copyFileSync(path.join(repo, 'parentodo-ios', 'scripts', name), path.join(scripts, name));
  }
  const paths = originals.map((file) => path.join(ios, file.slice('parentodo-ios/'.length)));
  // These fragments reproduce the corresponding source in commit 4411d81.
  const baseline = [
    'let identifier = "batch_daily_habits_\\(ids.hashValue)"\n',
    `private static func repeatingDateComponents(
        for descriptor: NotificationDescriptor
    ) -> DateComponents {
        let isDaily = descriptor.identifier.contains("briefing_today")
            || descriptor.identifier.contains("_initial_")
        let components: Set<Calendar.Component> = isDaily
            ? [.hour, .minute]
            : [.weekday, .hour, .minute]
        return Calendar.current.dateComponents(components, from: descriptor.triggerDate)
    }
`,
    `private struct TodoToggleContext: Sendable {
    let familyId: String
    let todoId: String
    let index: Int
    let currentStatus: TodoStatus
    let previousCompletedAt: Date?
    let previousCompletedBy: String?
    let actorMemberId: String
    let previousOccurredOn: String?
    let occurredOn: String?
}
`,
  ];
  baseline.push(fs.readFileSync(path.join(repo, originals[3]), 'utf8'));
  baseline.push(fs.readFileSync(path.join(repo, originals[4]), 'utf8'));
  paths.forEach((file, index) => {
    fs.mkdirSync(path.dirname(file), { recursive: true });
    fs.writeFileSync(file, baseline[index]);
  });
  const env = { ...process.env, SRCROOT: ios, DERIVED_FILE_DIR: derived };
  const build = () => spawnSync('bash', [path.join(scripts, 'check-habit-identifiers.sh')], { encoding: 'utf8', env });
  const run = () => spawnSync(path.join(derived, 'check-habit-identifiers'), [...paths, models], { encoding: 'utf8' });
  let result = build();
  assert.equal(result.status, 1, result.stderr);
  for (const rule of ['HABIT_ID', 'CADENCE_IDENTIFIER', 'TODO_TOGGLE_INDEX']) assert.match(result.stderr, new RegExp(`\\[${rule}\\]`));

  const clean = [
    replaceOnce(baseline[0], 'ids.hashValue', 'ids'),
    replaceOnce(baseline[1], 'descriptor.identifier.contains("briefing_today")\n            || descriptor.identifier.contains("_initial_")', 'true'),
    replaceOnce(baseline[2], '    let index: Int\n', '    let stableId: String\n'),
    baseline[3],
    baseline[4],
  ];
  paths.forEach((file, index) => fs.writeFileSync(file, clean[index]));
  result = run();
  assert.equal(result.status, 0, result.stderr);
  for (let index = 0; index < 3; index++) {
    fs.writeFileSync(paths[index], baseline[index]);
    result = run();
    assert.equal(result.status, 1, result.stderr);
    assert.match(result.stderr, new RegExp(`\\[${['HABIT_ID', 'CADENCE_IDENTIFIER', 'TODO_TOGGLE_INDEX'][index]}\\]`));
    fs.writeFileSync(paths[index], clean[index]);
  }
  fs.writeFileSync(paths[3], replaceOnce(clean[3], '        switch cadence {', '        _ = identifier.contains("_initial_")\n        switch cadence {'));
  result = run();
  assert.equal(result.status, 1, result.stderr);
  assert.match(result.stderr, /NotificationDescriptor.swift.*\[CADENCE_IDENTIFIER\]/);
  fs.writeFileSync(paths[3], clean[3]);
  for (const cadence of ['.daily', '.weekly', 'window == .today ? .daily : .weekly']) {
    fs.writeFileSync(paths[4], replaceOnce(clean[4], 'cadence: .once', `cadence: ${cadence}`));
    result = run();
    assert.equal(result.status, 1, result.stderr);
    assert.match(result.stderr, /BriefingScheduler\+Descriptors.swift.*\[BRIEFING_ONCE\]/);
  }
  fs.writeFileSync(paths[4], clean[4]);
  fs.writeFileSync(paths[1], clean[1] + '\n// descriptor.identifier.contains("briefing_today")\nlet sample = "descriptor.identifier.contains(\\"_initial_\\")"\nfunc unrelated() { descriptor.identifier.contains("briefing_today") }\n');
  fs.writeFileSync(paths[2], clean[2] + '\n// let index: Int\nlet example = "let index: Int"\nstruct OtherContext { let index: Int }\nstruct TodoMutationToken { var index: Int { 1 }; static let index = 2 }\n');
  assert.equal(run().status, 0);
  const token = path.join(models, 'MutationToken.swift');
  fs.writeFileSync(token, 'struct TodoRollbackToken { var todoIndex: Int { didSet {} } }\n');
  result = run();
  assert.equal(result.status, 1, result.stderr);
  assert.match(result.stderr, /\[TODO_TOGGLE_INDEX\]/);
  fs.unlinkSync(token);
  fs.writeFileSync(paths[0], 'let identifier = (\n');
  result = run();
  assert.equal(result.status, 1, result.stderr);
  assert.match(result.stderr, /could not be parsed/);
  fs.writeFileSync(paths[0], clean[0]);
  for (const file of paths) {
    fs.unlinkSync(file);
    result = run();
    assert.equal(result.status, 1, result.stderr);
    assert.match(result.stderr, /cannot read source/);
    fs.writeFileSync(file, clean[paths.indexOf(file)]);
  }
  fs.unlinkSync(path.join(scripts, 'check-habit-identifiers.swift'));
  assert.notEqual(build().status, 0);
});
