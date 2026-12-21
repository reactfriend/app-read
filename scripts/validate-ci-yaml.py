import sys, yaml

wf = yaml.safe_load(open('.github/workflows/ios-simulator.yml', 'rb'))
assert set(wf['jobs']) == {'build-and-shoot'}, wf['jobs'].keys()
steps = wf['jobs']['build-and-shoot']['steps']
print('workflow steps:', len(steps))
print('runs-on:', wf['jobs']['build-and-shoot']['runs-on'])

# 作业内注入的 python 脚本要能独立编译，避免 YAML 缩进把代码切坏
for step in steps:
    script = step.get('run', '')
    if "input('PY')" in script or "<<'PY'" in script:
        body = script.split("<<'PY'", 1)[1].split('\nPY\n', 1)[0]
        compile(body, '<injected>', 'exec')
        print('注入的 python 片段语法 OK，行数', len(body.strip().splitlines()))

py = yaml.safe_load(open('project.yml', 'rb'))
t = py['targets']['FileReader']
print('schemes:', list(py['schemes']))
print('sources:', t['sources'])
print('notes: 存在未使用的 key 时 XcodeGen 会静默忽略，这里只做结构确认')
