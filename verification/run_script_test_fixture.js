const { spawn } = require('child_process')

const marker = 'NetPotatoProbe: wrapper fixture complete'
const mode = process.env.NETPOTATO_WRAPPER_FIXTURE_MODE

if (mode === 'wrapper_fixture_success') {
    process.stdout.write(marker + '\n')
    console.error('NetPotatoProbe: wrapper fixture stderr complete')
} else if (mode === 'wrapper_fixture_nonzero') {
    process.stdout.write(marker + '\n')
    process.exitCode = 7
} else if (mode === 'wrapper_fixture_missing_marker') {
    process.stdout.write(marker.toUpperCase() + '\n')
    process.stdout.write(`${marker} is not an exact marker\n`)
} else if (mode === 'wrapper_fixture_script_error') {
    process.stdout.write(marker + '\n')
    console.error('SCRIPT ERROR: Assertion failed.')
} else if (mode === 'wrapper_fixture_overflow') {
    process.stdout.write(marker + '\n')
    process.stdout.write('x'.repeat(300000))
} else if (mode === 'wrapper_fixture_timeout' || mode === 'wrapper_fixture_orphan') {
    process.stdout.write(marker + '\n')
    const descendant = spawn(process.execPath, ['-e', 'setInterval(() => {}, 1000)'], { stdio: 'inherit' })
    process.stdout.write(`NetPotatoProbe: wrapper descendant pid ${descendant.pid}\n`)
    if (mode === 'wrapper_fixture_orphan') process.exit(0)
    setInterval(() => {}, 1000)
} else {
    console.error(`Unknown wrapper fixture mode: ${mode}`)
    process.exitCode = 2
}
