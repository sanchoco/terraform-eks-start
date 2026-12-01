podTemplate(yaml: '''
apiVersion: v1
kind: Pod
spec:
  containers:
    - name: maven
      image: maven:3.9.9-eclipse-temurin-21
      command: ["sleep", "infinity"]
    - name: dynamodb
      image: amazon/dynamodb-local@sha256:6ada631ec7aa5fc83446855eb17233e3dad184fec47477e8140c6c569cfe0c86
      args: ["-jar", "/home/dynamodblocal/DynamoDBLocal.jar", "-sharedDb", "-inMemory"]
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
    }
}