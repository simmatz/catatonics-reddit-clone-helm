{{/*
Labels for the metadata of every object.
Selectors of existing Deployments and StatefulSets cannot change, so selectors and Pod labels keep only `app`.
*/}}
{{- define "reddit.labels" -}}
app.kubernetes.io/part-of: reddit
app.kubernetes.io/managed-by: {{ .Release.Service }}
helm.sh/chart: {{ .Chart.Name }}-{{ .Chart.Version }}
{{- end }}

{{/* Address of the application as the browser sees it */}}
{{- define "reddit.origin" -}}
https://{{ required "host is required, set it in values-<env>.yaml" .Values.host }}
{{- end }}
