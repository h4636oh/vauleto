import { WordmarkDefs } from './lib.jsx'
import { Backdrop } from './fx.jsx'
import { ShapeDefs } from './shapes.jsx'
import { Header, Hero, Without } from './sections/Top.jsx'
import { Features, Privacy, Story } from './sections/Middle.jsx'
import { BrowserLink, Closing, Faq, Footer, Install, Themes } from './sections/Bottom.jsx'

export default function App() {
  return (
    <>
      <WordmarkDefs />
      <ShapeDefs />
      <Backdrop />
      <div className="grain" aria-hidden="true" />
      <Header />
      <main id="main">
        <Hero />
        <Without />
        <Story />
        <Privacy />
        <Closing />
        <Features />
        <BrowserLink />
        <Install />
        <Themes />
        <Faq />
      </main>
      <Footer />
    </>
  )
}
