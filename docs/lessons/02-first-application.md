# Lesson 2: Your first Application

An `Application` = **source** (repo + path + revision) → **destination** (cluster + namespace).

## Exercise: create one by hand (then throw it away)

```bash
argocd app create guestbook \
  --repo https://github.com/argoproj/argocd-example-apps.git \
  --path guestbook --dest-server https://kubernetes.default.svc --dest-namespace guestbook \
  --sync-option CreateNamespace=true
argocd app get guestbook        # OutOfSync / Missing: nothing applied yet
argocd app diff guestbook       # what would change
argocd app sync guestbook
argocd app wait guestbook --health
argocd app history guestbook
argocd app delete guestbook --cascade
```

Now look at how the same thing is written declaratively: `bootstrap/root-app.yaml`.

**Production rule:** never create Applications with the CLI/UI. Everything is YAML in Git, so it is
reviewed, versioned and recreated automatically after a disaster.

## Things to notice
- `finalizers: resources-finalizer.argocd.argoproj.io` → deleting the Application also deletes its resources. Without it, resources are left behind (orphaned).
- `targetRevision` can be a branch, tag or commit SHA. Prod setups often pin a tag.
