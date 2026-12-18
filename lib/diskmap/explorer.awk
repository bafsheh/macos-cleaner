# Read a full scan snapshot and write ui_picker rows (ID, label, detail, KB).
# Navigation uses inclusive sizes. Owners use only each path's own share:
# subtract every listed child once, independent of input order or tile limits.
BEGIN {
    FS = OFS = "\t"
    root = ENVIRON["DM_ROOT"]
    home = ENVIRON["HOME"]
    issues = ENVIRON["DM_ISSUES"]
    if (mode == "folders" || mode == "finder") {
        while ((getline path < issues) > 0) {
            if (index(path, root "/") != 1) continue
            split(substr(path, length(root) + 2), parts, "/")
            partial[root "/" parts[1]] = 1
        }
        close(issues)
    }
}

# Match complete components relative to home. More specific rules come first.
# A label here is informational only and never grants cleanup permission.
function owner(p,    r) {
    r = substr(p, length(home) + 2)
    if (r ~ /^(\.docker|Library\/Containers\/com\.docker\.docker|Library\/Group Containers\/group\.com\.docker)(\/|$)/) return "Docker Desktop"
    if (r ~ /^\.colima(\/|$)/) return "Colima"
    if (r ~ /^(\.orbstack|Library\/Group Containers\/HUAQ24HBR6\.dev\.orbstack)(\/|$)/) return "OrbStack"
    if (r ~ /^Library\/Developer\/CoreSimulator(\/|$)/) return "iOS simulators"
    if (r ~ /^Library\/Developer\/Xcode\/Archives(\/|$)/) return "Xcode archives"
    if (r ~ /^Library\/Developer(\/|$)/) return "Xcode & developer tools"
    if (r ~ /^(Library\/Android|\.android)(\/|$)/) return "Android"
    if (r ~ /^\.npm(\/|$)/) return "npm"
    if (r ~ /^(\.pnpm-store|Library\/(Caches\/)?pnpm)(\/|$)/) return "pnpm"
    if (r ~ /^(\.yarn|\.cache\/yarn|Library\/Caches\/Yarn)(\/|$)/) return "Yarn"
    if (r ~ /^\.bun(\/|$)/) return "Bun"
    if (r ~ /^\.cargo(\/|$)/) return "Cargo"
    if (r ~ /^\.rustup(\/|$)/) return "Rust toolchains"
    if (r ~ /^\.gradle(\/|$)/) return "Gradle"
    if (r ~ /^\.m2(\/|$)/) return "Maven"
    if (r ~ /^(go\/pkg|Library\/Caches\/go-build)(\/|$)/) return "Go"
    if (r ~ /^(\.cache|Library\/Caches)\/(uv|pip|pypoetry)(\/|$)/) return "Python tools"
    if (r ~ /^Library\/Caches\/Homebrew(\/|$)/) return "Homebrew"
    if (r ~ /^\.ollama(\/|$)/) return "Ollama"
    if (r ~ /^\.cache\/huggingface(\/|$)/) return "Hugging Face"
    if (r ~ /^(\.lmstudio|\.cache\/lm-studio)(\/|$)/) return "LM Studio"
    if (r ~ /^Library\/Application Support\/MobileSync(\/|$)/) return "Device backups"
    if (r ~ /^Library\/Mail(\/|$)/) return "Mail"
    if (r ~ /^Library\/Messages(\/|$)/) return "Messages"
    if (r ~ /^(\.cache|Library\/Caches)(\/|$)/) return "App caches"
    if (r ~ /^Library\/Logs(\/|$)/) return "Logs"
    if (r ~ /^\.Trash(\/|$)/) return "Trash"
    if (r ~ /^(Documents|Desktop|Downloads|Music|Movies|Pictures)(\/|$)/) return "Personal folders"
    if (r ~ /^([Pp]rojects|Developer|[Cc]ode|[Rr]epos|[Ww]orkspace|src)(\/|$)/) return "Projects"
    if (r ~ /^(\.lima|\.minikube|\.local\/share\/containers)(\/|$)/) return "Container VMs"
    if (r ~ /^(Parallels|Virtual Machines\.localized|Library\/Containers\/com\.utmapp\.UTM)(\/|$)/) return "Virtual machines"
    if (r ~ /^Library\/Application Support(\/|$)/) return "App data"
    if (r ~ /^Library\/(Containers|Group Containers)(\/|$)/) return "App containers"
    if (r ~ /^Applications(\/|$)/) return "Applications"
    return "Other"
}

function row(p, kb, detail,    label) {
    label = p
    sub(/^.*\//, "", label)
    printf "%s\t%s\t%s\t%.0f\n", p, label, detail, kb
}

$1 ~ /^[0-9]+$/ && $2 !~ /[[:cntrl:]]/ && ($2 == root || index($2, root "/") == 1) {
    p = $2
    parent = p
    sub(/\/[^\/]+$/, "", parent)
    isfile = ($4 == "file")
    if (mode == "folders" || mode == "finder") {
        if (parent == root && (!isfile || mode == "finder"))
            row(p, $1, isfile ? "File" : (partial[p] ? "Folder (partial)" : "Folder"))
        next
    }
    sizes[p] = $1
    if (p != root) children[parent] += $1
    names[p] = owner(isfile ? parent : p)
}

END {
    for (p in sizes) {
        own = sizes[p] - children[p]
        if (own <= 0) continue
        name = names[p]
        if (mode == "paths" && name == selected)
            row(p, own, "~" substr(p, length(home) + 1))
        totals[name] += own
        count[name]++
    }
    if (mode == "owners")
        for (name in totals)
            printf "%s\t%s\t%d %s\t%.0f\n", name, name, count[name], (count[name] == 1 ? "path" : "paths"), totals[name]
}
