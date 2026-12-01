podTemplate(yaml: '''
apiVersion: v1
kind: Pod
spec:
  serviceAccountName: comments-ci
  containers:
    - name: maven
      image: maven:3.9.9-eclipse-temurin-21
      command: ["sleep", "infinity"]
    - name: dynamodb
      image: amazon/dynamodb-local@sha256:6ada631ec7aa5fc83446855eb17233e3dad184fec47477e8140c6c569cfe0c86
      args: ["-jar", "/home/dynamodblocal/DynamoDBLocal.jar", "-sharedDb", "-inMemory"]
    - name: buildkit
      image: moby/buildkit:v0.35.1-rootless
      args:
        - --oci-worker-no-process-sandbox
      securityContext:
        runAsUser: 1000
        runAsGroup: 1000
        seccompProfile:
          type: Unconfined
        appArmorProfile:
          type: Unconfined
      volumeMounts:
      - mountPath: /home/user/.local/share/buildkit
        name: buildkitd
  volumes:
    - name: buildkitd
      emptyDir: {}
''') {
    node(POD_LABEL) {
        stage('Checkout') {
            checkout scm
            sh 'git rev-parse HEAD'
            sh 'test -f app/pom.xml'
        }
        stage('Test and package') {
            container('maven') {
                sh 'curl -sS -o /dev/null --retry 10 --retry-connrefused --retry-delay 1 --max-time 3 http://127.0.0.1:8000/'
                sh 'mvn -B -f app/pom.xml package'
                sh 'test -s app/target/comments.jar'
            }
        }
        stage('Build image') {
            container('buildkit') {
                sh 'buildctl debug workers'

                sh 'buildctl build \
                --frontend dockerfile.v0 \
                --local context=app \
                --local dockerfile=app \
                --opt platform=linux/amd64 \
                --output type=oci,dest=comments-image.tar'

                sh 'test -s comments-image.tar'
                sh 'tar -tf comments-image.tar | grep -Fx index.json'
            }
        }
    }
}