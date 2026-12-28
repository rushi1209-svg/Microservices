{{- define "processor.name" -}}
{{- .Release.Name -}}
{{- end }}

{{- define "processor.labels" -}}
app: {{ include "processor.name" . }}
app.kubernetes.io/name: {{ include "processor.name" . }}
app.kubernetes.io/part-of: stream-processors
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{- define "processor.kafkaSecret" -}}
{{ include "processor.name" . }}-kafka
{{- end }}

{{/* Same hardening as the microservices chart (Kyverno policies require it). */}}
{{- define "processor.podSecurityContext" -}}
runAsNonRoot: true
runAsUser: 1000
runAsGroup: 1000
seccompProfile:
  type: RuntimeDefault
{{- end }}

{{- define "processor.containerSecurityContext" -}}
allowPrivilegeEscalation: false
readOnlyRootFilesystem: true
capabilities:
  drop: ["ALL"]
{{- end }}
