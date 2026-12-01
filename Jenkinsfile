podTemplate {
    node(POD_LABEL) {
        stage('Checkout') {
            checkout scm
            sh 'git rev-parse HEAD'
            sh 'test -f app/pom.xml'
        }
    }
}